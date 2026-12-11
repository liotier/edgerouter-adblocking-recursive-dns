#!/bin/bash
# build-static.sh - cross-build the static blocker binary (MIPS32r2, big-endian, o32) for the Octeon EdgeRouters.
#
# Needs (Debian/Ubuntu): gcc-mips-linux-gnu, libc6-dev-mips-cross, binutils-mips-linux-gnu, make, patch, gnupg, curl.
#   VER=2.91 REV=r3 ./dnsmasq/build-static.sh
# Output: dist/dnsmasq-blocker-$VER$REV-mips-static and its .sha256.
# Offline: TARBALL=/path/dnsmasq-2.91.tar.gz SIGNATURE=/path/dnsmasq-2.91.tar.gz.asc KEYFILE=/path/srkgpg.txt
#
# The release tarball is verified against Simon Kelley's signing key, whose fingerprint is pinned below.
# Patches applied, in order: dnsmasq/patches/0001-numeric-ids.patch, 0002-lookup-next-diff.patch.
set -eu
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
VER=${VER:-2.91}; REV=${REV:-r3}
CROSS=${CROSS:-mips-linux-gnu}
KEYFPR=D6EACBD6EE46B834248D111215CDDA6AE19135A2
BASE=https://thekelleys.org.uk/dnsmasq
WORK=${WORK:-$(mktemp -d /tmp/dnsmasq-build.XXXXXX)}
OUT=$HERE/dist/dnsmasq-blocker-$VER$REV-mips-static
die() { echo "ERROR: $*" >&2; exit 1; }
for c in "$CROSS-gcc" "$CROSS-strip" make patch gpg sha256sum; do command -v "$c" >/dev/null 2>&1 || die "missing command: $c"; done
mkdir -p "$WORK" "$HERE/dist"; cd "$WORK"

# ---- 1. source tarball, verified
TARBALL=${TARBALL:-}; SIGNATURE=${SIGNATURE:-}; KEYFILE=${KEYFILE:-}
if [ -z "$TARBALL" ]; then
  command -v curl >/dev/null 2>&1 || die "missing command: curl"
  curl -fsSLO "$BASE/dnsmasq-$VER.tar.gz"; curl -fsSLO "$BASE/dnsmasq-$VER.tar.gz.asc"; curl -fsSLO "$BASE/../srkgpg.txt"
  TARBALL=$WORK/dnsmasq-$VER.tar.gz; SIGNATURE=$TARBALL.asc; KEYFILE=$WORK/srkgpg.txt
fi
export GNUPGHOME=$WORK/gnupg; mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
gpg --batch --quiet --import "$KEYFILE" 2>/dev/null
gpg --batch --with-colons --fingerprint 2>/dev/null | awk -F: '$1=="fpr" {print $10}' | grep -qx "$KEYFPR" || die "signing key fingerprint is not $KEYFPR"
gpg --batch --status-fd 1 --verify "$SIGNATURE" "$TARBALL" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG $KEYFPR" || die "signature check failed for $TARBALL"
echo "==> signature OK ($KEYFPR), tarball sha256 $(sha256sum "$TARBALL" | cut -d' ' -f1)"

# ---- 2. patch
rm -rf "$WORK/src"; mkdir "$WORK/src"; tar --no-same-owner -xzf "$TARBALL" -C "$WORK/src"
cd "$WORK/src/dnsmasq-$VER"
for p in "$HERE"/dnsmasq/patches/0001-numeric-ids.patch "$HERE"/dnsmasq/patches/0002-lookup-next-diff.patch; do
  patch -p1 -s < "$p" || die "patch failed: $p"; echo "==> applied $(basename "$p")"
done

# ---- 3. build: no DBus, DHCP, TFTP, scripts, auth server, ipset/nftset, conntrack, IDN, inotify, ubus
make -j"$(nproc)" CC="$CROSS-gcc" CFLAGS="-O2 -mfp32" \
  COPTS="-DNO_DBUS -DNO_DHCP -DNO_DHCP6 -DNO_TFTP -DNO_SCRIPT -DNO_AUTH -DNO_IPSET -DNO_NFTSET -DNO_CONNTRACK -DNO_IDN -DNO_INOTIFY -DNO_UBUS" \
  LDFLAGS="-static" >"$WORK/make.log" 2>&1 || { tail -20 "$WORK/make.log"; die "make failed (log: $WORK/make.log)"; }
"$CROSS-strip" -o "$OUT" src/dnsmasq
chmod 755 "$OUT"; ( cd "$HERE/dist" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" )

# ---- 4. report
echo "==> $OUT"; cat "$OUT.sha256"
if command -v readelf >/dev/null 2>&1; then
  readelf -h "$OUT" | grep -E 'Class|Data|Machine|Flags'
  readelf -d "$OUT" 2>&1 | grep -q NEEDED && die "binary is not static" || echo "static: no NEEDED entries"
fi
echo "(build tree kept in $WORK; run localdns installer with --binary $OUT)"
