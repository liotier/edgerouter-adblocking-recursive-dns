#!/bin/bash
# build-static.sh - cross-build a static Unbound (and ldns's drill, the kit's query tool) for 32-bit
# big-endian MIPS (o32), the userland of the Octeon EdgeRouters, with OpenSSL and expat built in. Same
# toolchain and flags as the blocker (build/dnsmasq/build-static.sh). Release tarballs pinned by SHA-256 in
# build/unbound/UPSTREAM; nothing is patched.
#
# Needs (Debian/Ubuntu): curl make perl gcc-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu
#
#   build/unbound/build-static.sh
#   SRC_CACHE=/dir/with/the/tarballs build/unbound/build-static.sh       # offline
#
# Output (localdns/dist/):
#   unbound-<version>-mips-static.tar.gz          bin/unbound, bin/unbound-checkconf, bin/drill, licences
#   unbound-<version>-mips-static.tar.gz.sha256
#
# Reproducibility: the configure lines (printed by `unbound -V`) and OpenSSL's directories hold the build
# paths, so the build directory is fixed (WORK below) and SOURCE_DATE_EPOCH comes from UPSTREAM. The binaries
# are BSD (Unbound, ldns), Apache-2.0 (OpenSSL) and MIT (expat) licensed: no source archive is required; the
# licence texts travel in the tarball.
#
# Static glibc: getpwnam() and getaddrinfo() would need NSS modules at run time. The kit's configuration
# avoids both (username: "", numeric addresses only); the link warnings about them are expected.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
# shellcheck source=build/unbound/UPSTREAM
. "$HERE/UPSTREAM"
export SOURCE_DATE_EPOCH
CROSS=${CROSS-mips-linux-gnu}
CFLAGS_EXTRA=${CFLAGS_EXTRA--mfp32}     # o32 hard-float with 32-bit FPRs, as the router's own binaries
DIST=${DIST:-$REPO/localdns/dist}
WORK=${WORK:-/tmp/localdns-unbound-build}
SRC_CACHE=${SRC_CACHE:-$WORK/download}
JOBS=${JOBS:-$(nproc)}
die() { echo "ERROR: $*" >&2; exit 1; }
say() { echo "==> $*"; }

CC=$CROSS-gcc; STRIP=$CROSS-strip; READELF=$CROSS-readelf
for c in curl make perl tar gzip xz sha256sum "$CC" "$STRIP" "$READELF" "$CROSS-ar" "$CROSS-ranlib"; do
  command -v "$c" >/dev/null 2>&1 || die "missing command: $c"
done
case "$WORK" in /tmp/localdns-unbound-build) ;; *) say "WORK=$WORK: the binaries will not match the committed checksum" ;; esac
rm -rf "${WORK:?}/src" "${WORK:?}/sysroot" "${WORK:?}/stage" "${WORK:?}/atomic"
mkdir -p "$SRC_CACHE" "$WORK/src" "$WORK/sysroot" "$WORK/stage" "$DIST"
SYSROOT=$WORK/sysroot
HOST=$CROSS
export CC AR=$CROSS-ar RANLIB=$CROSS-ranlib STRIP
export CFLAGS="-O2 $CFLAGS_EXTRA -ffile-prefix-map=$WORK/src/=" LDFLAGS=""

# ---- 1. sources, checked against the pinned SHA-256
fetch() {   # name url sha256
  local f; f=$SRC_CACHE/$(basename "$2")
  if [ ! -s "$f" ]; then say "downloading $2"; curl -fsSL --retry 3 -o "$f.part" "$2" && mv -f "$f.part" "$f" || die "download failed: $2"; fi
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$3" ] || die "checksum mismatch: $f (pinned in build/unbound/UPSTREAM)"
  tar -xf "$f" -C "$WORK/src" || die "cannot unpack $f"
  say "$1: $(basename "$f") matches its pinned SHA-256"
}
fetch expat   "$EXPAT_URL"   "$EXPAT_SHA256"
fetch openssl "$OPENSSL_URL" "$OPENSSL_SHA256"
fetch ldns    "$LDNS_URL"    "$LDNS_SHA256"
fetch unbound "$UNBOUND_URL" "$UNBOUND_SHA256"

run() {   # log-name command...: run quietly, show the end of the log on failure
  local log=$WORK/$1.log; shift
  "$@" >"$log" 2>&1 || { tail -30 "$log"; die "failed: $* (log: $log)"; }
}

# ---- 2. expat (static library only)
cd "$WORK/src/expat-$EXPAT_VERSION"
run expat-configure ./configure --host="$HOST" --prefix="$SYSROOT" --disable-shared --enable-static \
  --without-docbook --without-examples --without-tests --without-xmlwf
run expat-make make -j"$JOBS" install
say "expat $EXPAT_VERSION built"

# ---- 3. OpenSSL (static libcrypto and libssl; no engines, no dynamic loading, no command-line tool).
# OPENSSLDIR is where libcrypto would look for openssl.cnf: a directory that does not exist on the router,
# so that the router's own (Debian 9, OpenSSL 1.1) configuration is never read.
cd "$WORK/src/openssl-$OPENSSL_VERSION"
run openssl-configure ./Configure linux-mips32 --cross-compile-prefix= --prefix="$SYSROOT" --libdir=lib \
  --openssldir=/config/user-data/localdns/unbound/ssl \
  no-shared no-dso no-engine no-module no-tests no-docs no-apps no-ui-console no-quic $CFLAGS_EXTRA
run openssl-make make -j"$JOBS" build_libs
run openssl-install make install_dev
# OpenSSL 3's thread code uses 64-bit atomics, which 32-bit MIPS implements in GCC's libatomic. A static link
# resolves left to right and the configure scripts and libtool below put libraries in orders we do not
# control, so libatomic's objects go into libcrypto.a itself (GCC Runtime Library Exception: static linking
# allowed). ar D: deterministic member headers.
mkdir -p "$WORK/atomic"; ( cd "$WORK/atomic" && "$AR" x "$("$CC" -print-file-name=libatomic.a)" && "$AR" rcsD "$SYSROOT/lib/libcrypto.a" ./*.o ) \
  || die "cannot add libatomic to libcrypto.a"
say "OpenSSL $OPENSSL_VERSION built"
SSL_LIBS="-L$SYSROOT/lib -lssl -lcrypto -lpthread"

# ---- 4. ldns, for drill (the router has no dig)
cd "$WORK/src/ldns-$LDNS_VERSION"
run ldns-configure ./configure --host="$HOST" --prefix=/usr --with-ssl="$SYSROOT" --with-drill \
  --without-pyldns --without-pyldnsx --disable-shared --enable-static --disable-rpath --disable-gost \
  LIBS="$SSL_LIBS"
run ldns-make make -j"$JOBS" lib drill LDFLAGS="-all-static"
"$STRIP" -o "$WORK/stage/drill" drill/drill
say "ldns $LDNS_VERSION drill built"

# ---- 5. Unbound: built-in event loop (no libevent), no Python, no DNSCrypt, no DNS over HTTPS/QUIC, no
# systemd notify, no GOST (DNSSEC algorithm 12, which OpenSSL 3 only offers through an engine; RFC 8624
# deprecates it: such zones validate as insecure). The defaults (paths, user name) are overridden by the
# kit's configuration file.
cd "$WORK/src/unbound-$UNBOUND_VERSION"
run unbound-configure ./configure --host="$HOST" --prefix=/usr --sysconfdir=/etc \
  --with-ssl="$SYSROOT" --with-libexpat="$SYSROOT" --enable-fully-static --disable-shared \
  --disable-flto --disable-rpath --without-pythonmodule --without-pyunbound --without-libevent \
  --without-libnghttp2 --without-libngtcp2 --disable-dnscrypt --disable-systemd --disable-gost \
  --with-username="" --with-chroot-dir="" --with-pidfile="" \
  LIBS="$SSL_LIBS"
# The tarball ships the configuration parser already generated (util/configlexer.c, util/configparser.c/.h),
# but the Makefile regenerates the lexer whenever flex is installed (it touches configparser.h, which makes
# configlexer.c look stale): the result then depends on the host's flex. Seen on 2026-12-12, CI's runner has
# flex, the session's sandbox did not, and the hashes differed. LEX=: YACC=: keeps upstream's files, and the
# check below fails the build if they changed anyway.
gen=(util/configlexer.c util/configparser.c util/configparser.h)
gen_sums=$(sha256sum "${gen[@]}")
run unbound-make make -j"$JOBS" LEX=: YACC=: unbound unbound-checkconf
[ "$(sha256sum "${gen[@]}")" = "$gen_sums" ] || die "the build regenerated Unbound's parser files (flex or bison ran)"
for b in unbound unbound-checkconf; do "$STRIP" -o "$WORK/stage/$b" "$b"; done
say "Unbound $UNBOUND_VERSION built"

# ---- 6. package: binaries and licences in a deterministic tarball
NAME=unbound-$UNBOUND_VERSION-${CROSS%%-*}-static
PKG=$WORK/pkg/$NAME
rm -rf "$WORK/pkg"; mkdir -p "$PKG/bin" "$PKG/licences"
install -m 755 "$WORK/stage/unbound" "$WORK/stage/unbound-checkconf" "$WORK/stage/drill" "$PKG/bin/"
cp "$WORK/src/unbound-$UNBOUND_VERSION/LICENSE" "$PKG/licences/unbound.LICENSE"
cp "$WORK/src/ldns-$LDNS_VERSION/LICENSE"       "$PKG/licences/ldns.LICENSE"
cp "$WORK/src/openssl-$OPENSSL_VERSION/LICENSE.txt" "$PKG/licences/openssl.LICENSE"
cp "$WORK/src/expat-$EXPAT_VERSION/COPYING"     "$PKG/licences/expat.COPYING"
cat > "$PKG/VERSIONS" <<EOF
unbound $UNBOUND_VERSION  sha256 $UNBOUND_SHA256  $UNBOUND_URL
ldns    $LDNS_VERSION   sha256 $LDNS_SHA256  $LDNS_URL
openssl $OPENSSL_VERSION  sha256 $OPENSSL_SHA256  $OPENSSL_URL
expat   $EXPAT_VERSION  sha256 $EXPAT_SHA256  $EXPAT_URL
built with $("$CC" --version | head -1), static, $CROSS, CFLAGS="-O2 $CFLAGS_EXTRA"
build script: https://github.com/liotier/edgerouter-adblocking-recursive-dns (build/unbound/)
EOF
OUT=$DIST/$NAME.tar.gz
tar --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner --mode='u+rwX,go+rX,go-w' \
    -C "$WORK/pkg" -cf - "$NAME" | gzip -n -9 > "$OUT"
( cd "$DIST" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" )

# ---- 7. report
for b in unbound unbound-checkconf drill; do
  f=$PKG/bin/$b
  hdr=$("$READELF" -h "$f") || die "$READELF cannot read $b"
  if "$READELF" -d "$f" | grep -q NEEDED; then die "$b is not static"; fi
  printf '%-18s %8d bytes  %s\n' "$b" "$(stat -c %s "$f")" "$(awk -F: '/Flags/ {gsub(/^ +/, "", $2); print $2}' <<< "$hdr")"
done
# per file, so that two builds that differ can be compared from their logs alone
( cd "$WORK/pkg" && find "$NAME" -type f | sort | xargs sha256sum )
say "$OUT"; cat "$OUT.sha256"
