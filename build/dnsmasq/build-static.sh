#!/bin/bash
# build-static.sh - cross-build the blocker's dnsmasq: upstream dnsmasq, unmodified, statically linked,
# 32-bit big-endian MIPS32r2 (o32), the userland of the Cavium Octeon EdgeRouters (ER-6P, and probably
# ER-4/ER-8/ER-Pro: untested). It does NOT run on the little-endian MediaTek models (ER-X family).
#
# Needs (Debian/Ubuntu): git gnupg make gcc-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu
#
#   build/dnsmasq/build-static.sh                       # the commit pinned in build/dnsmasq/UPSTREAM
#   DNSMASQ_COMMIT=<40-hex> build/dnsmasq/build-static.sh
#   GIT_DIR_CACHE=/path/to/existing/clone KEYFILE=/path/srkgpg.txt build/dnsmasq/build-static.sh   # offline
#   CROSS= CFLAGS_EXTRA= build/dnsmasq/build-static.sh  # native build (for tests on the build host)
#
# What it does, in order:
#   1. fetch upstream git (https://thekelleys.org.uk/git/dnsmasq.git) and check out the pinned commit;
#   2. verify that commit's OpenPGP signature against Simon Kelley's key, whose full fingerprint is pinned
#      below (upstream signs every commit it publishes; release tags are not signed);
#   3. export the tree with `git archive` (also written to dist/ as the GPL "corresponding source");
#   4. apply the patches in build/dnsmasq/patches/*.patch, if any (there are none today: see UPSTREAM);
#   5. build with the DNS-forwarder subset only, -static, strip; write the binary and its .sha256 to dist/.
#
# Output (localdns/dist/):
#   dnsmasq-<describe>-mips-static          e.g. dnsmasq-2.93-62-g8c43e4d-mips-static
#   dnsmasq-<describe>-mips-static.sha256
#   dnsmasq-<describe>-source.tar.gz         the exact tree that was compiled (plus any patches applied)
#   dnsmasq-<describe>-source.tar.gz.sha256
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
# shellcheck source=build/dnsmasq/UPSTREAM
. "$HERE/UPSTREAM"                      # DNSMASQ_GIT_URL, DNSMASQ_COMMIT_PINNED, DNSMASQ_KEY_FPR
COMMIT=${DNSMASQ_COMMIT:-$DNSMASQ_COMMIT_PINNED}
GIT_URL=${DNSMASQ_GIT_URL_OVERRIDE:-$DNSMASQ_GIT_URL}
KEYFPR=$DNSMASQ_KEY_FPR
CROSS=${CROSS-mips-linux-gnu}           # empty = native build
CFLAGS_EXTRA=${CFLAGS_EXTRA--mfp32}     # o32 hard-float with 32-bit FPRs, as the router's own binaries
DIST=${DIST:-$REPO/localdns/dist}
WORK=${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/dnsmasq-build.XXXXXX")}
CACHE=${GIT_DIR_CACHE:-$WORK/dnsmasq.git}
die() { echo "ERROR: $*" >&2; exit 1; }
say() { echo "==> $*"; }

[[ $COMMIT =~ ^[0-9a-f]{40}$ ]] || die "DNSMASQ_COMMIT must be a full 40-hex commit id, got '$COMMIT'"
CC=${CROSS:+$CROSS-}gcc; STRIP=${CROSS:+$CROSS-}strip
for c in git gpg make "$CC" "$STRIP" sha256sum tar gzip; do command -v "$c" >/dev/null 2>&1 || die "missing command: $c"; done
mkdir -p "$WORK" "$DIST"

# ---- 1. source
if [ -d "$CACHE/objects" ] || [ -d "$CACHE/.git" ]; then
  say "using git cache $CACHE"
  git -C "$CACHE" cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C "$CACHE" fetch -q "$GIT_URL" || die "fetch failed"
else
  say "cloning $GIT_URL"
  git clone -q --bare "$GIT_URL" "$CACHE" || die "clone failed (git:// is often firewalled; https works)"
fi
git -C "$CACHE" cat-file -e "$COMMIT^{commit}" 2>/dev/null || die "commit $COMMIT not found in $GIT_URL"

# ---- 2. signature
export GNUPGHOME=$WORK/gnupg; mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
if [ -z "${KEYFILE:-}" ]; then
  KEYFILE=$WORK/srkgpg.txt
  curl -fsSL -o "$KEYFILE" https://thekelleys.org.uk/srkgpg.txt || die "cannot download the signing key; pass KEYFILE="
fi
gpg --batch --quiet --import "$KEYFILE" 2>/dev/null
gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="fpr" {print $10}' | grep -qx "$KEYFPR" \
  || die "the key file does not contain the pinned key $KEYFPR"
git -C "$CACHE" verify-commit --raw "$COMMIT" 2>&1 | grep -qE "^\[GNUPG:\] VALIDSIG (.* )?$KEYFPR( |\$)" \
  || die "commit $COMMIT is not signed by $KEYFPR"
DESCRIBE=$(git -C "$CACHE" describe --tags "$COMMIT" | sed 's/^v//')
say "commit $COMMIT ($DESCRIBE) signed by $KEYFPR"

# ---- 3. export the tree (this archive is the corresponding source of the binary)
SRCDIR=$WORK/dnsmasq-$DESCRIBE
rm -rf "$SRCDIR"; mkdir -p "$SRCDIR"
git -C "$CACHE" archive --format=tar "$COMMIT" | tar -x -C "$SRCDIR"

# ---- 4. local patches (none expected; kept as a mechanism)
shopt -s nullglob
PATCHES=("$HERE"/patches/*.patch)
for p in "${PATCHES[@]}"; do patch -d "$SRCDIR" -p1 -s < "$p" || die "patch failed: $p"; say "applied $(basename "$p")"; done
SUFFIX=""; [ ${#PATCHES[@]} -gt 0 ] && SUFFIX="+local${#PATCHES[@]}"
VERSION_STR=$DESCRIBE$SUFFIX
# git archive leaves VERSION as an unexpanded "$Format:%d$" outside a tag; bld/get-version then prints
# UNKNOWN. Writing the describe string there is upstream's own mechanism (get-version cats the file).
echo "$VERSION_STR" > "$SRCDIR/VERSION"
# Deterministic archive: sorted names, the commit's time, root ownership, and normalized modes (git archive
# writes 664/775 and the extraction applies the umask only for non-root users, so modes differ between hosts).
SRC_TGZ=$DIST/dnsmasq-$VERSION_STR-source.tar.gz
tar --sort=name --mtime="@$(git -C "$CACHE" log -1 --format=%ct "$COMMIT")" --owner=0 --group=0 --numeric-owner \
    --mode='u+rwX,go+rX,go-w' -C "$WORK" -cf - "dnsmasq-$DESCRIBE" | gzip -n -9 > "$SRC_TGZ"
( cd "$DIST" && sha256sum "$(basename "$SRC_TGZ")" > "$(basename "$SRC_TGZ").sha256" )

# ---- 5. build: a DNS forwarder only (no DHCP, TFTP, scripts, DBus, ...)
ARCH=${CROSS%%-*}; ARCH=${ARCH:-$(uname -m)}        # mips, mipsel, ... or the host's
OUT=$DIST/dnsmasq-$VERSION_STR-$ARCH-static
COPTS="-DNO_DBUS -DNO_DHCP -DNO_DHCP6 -DNO_TFTP -DNO_SCRIPT -DNO_AUTH -DNO_IPSET -DNO_NFTSET -DNO_CONNTRACK -DNO_IDN -DNO_INOTIFY -DNO_UBUS"
make -C "$SRCDIR" -j"$(nproc)" CC="$CC" CFLAGS="-O2 $CFLAGS_EXTRA" COPTS="$COPTS" LDFLAGS="-static" \
     >"$WORK/make.log" 2>&1 \
  || { tail -25 "$WORK/make.log"; die "make failed (log: $WORK/make.log)"; }
"$STRIP" -o "$OUT" "$SRCDIR/src/dnsmasq"; chmod 755 "$OUT"
( cd "$DIST" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" )

# ---- 6. report
say "$OUT"; cat "$OUT.sha256"
if command -v readelf >/dev/null 2>&1; then
  readelf -h "$OUT" | grep -E 'Class|Data|Machine|Flags' || true
  if readelf -d "$OUT" 2>&1 | grep -q NEEDED; then die "binary is not static"; else echo "static: no NEEDED entries"; fi
fi
echo "source archive: $SRC_TGZ"; cat "$SRC_TGZ.sha256"
echo "(build tree kept in $WORK)"
