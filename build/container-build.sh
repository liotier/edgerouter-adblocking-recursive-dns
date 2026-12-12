#!/bin/bash
# container-build.sh - runs INSIDE a clean ubuntu:24.04 container, started by build/release.sh.
# Installs the cross toolchain, builds the blocker and Unbound from a copy of the repository mounted read-only
# at /src, and writes the outputs (binaries, source archive, their .sha256) as a tar stream on stdout. Everything else
# goes to stderr. Run as root inside the container (apt-get).
set -euo pipefail
SRC=${SRC:-/src}
export DEBIAN_FRONTEND=noninteractive
{
  echo "==> installing the cross toolchain (Ubuntu 24.04)"
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends ca-certificates curl git gnupg make perl xz-utils \
    gcc-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu >/dev/null
  # extra CA certificates mounted by the caller (ENGINE_ARGS in release.sh), e.g. a TLS-inspecting proxy
  if ls /usr/local/share/ca-certificates/*.crt >/dev/null 2>&1; then update-ca-certificates >/dev/null 2>&1; fi
  echo "==> toolchain (the committed checksums were made with gcc-12-mips-linux-gnu 12.4.0-2ubuntu1~24.04cross8,"
  echo "    libc6-dev-mips-cross 2.39-0ubuntu8cross2, binutils-mips-linux-gnu 2.42-2ubuntu1cross5):"
  dpkg-query -W -f '    ${Package} ${Version}\n' gcc-12-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu
  BUILD=$(mktemp -d); OUT=$(mktemp -d)
  cp -a "$SRC/." "$BUILD/"
  DIST=$OUT "$BUILD/build/dnsmasq/build-static.sh"
  DIST=$OUT "$BUILD/build/unbound/build-static.sh"
} >&2
tar -C "$OUT" -cf - .
