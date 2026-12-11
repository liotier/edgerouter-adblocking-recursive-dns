#!/bin/bash
# install.sh - install or upgrade the local DNS stack on an Octeon EdgeRouter. Idempotent.
# It never touches the EdgeOS configuration (wiring the router's dnsmasq to the stack is a separate,
# reversible step, see docs/guide/deployment.md) and never overwrites a configuration file of yours.
#
#   sudo ./install/install.sh [options]
#     --home DIR          install root (default /config/user-data/localdns; /config survives firmware upgrades)
#     --binary FILE       blocker binary (default: newest dist/dnsmasq-*-mips-static; needs FILE.sha256)
#     --debs-dir DIR      take the pinned Debian packages from DIR when present instead of downloading them
#     --import-pilot DIR  reuse a pilot's blocker directory: sources.conf, allow.txt, extra-block.txt, cache/, blocklist.conf
#     --no-fetch          never download anything (packages must be present)
#     --no-start          install only, start nothing
# Test hooks: ROOT=/tmp/x (prefix for /etc and /config/scripts), SYSTEMCTL=cmd, SKIP_ARCH_CHECK=1, SKIP_EXEC_CHECK=1.
set -eu
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}
ROOT=${ROOT:-}; SYSTEMCTL=${SYSTEMCTL:-systemctl}
BINARY=""; DEBS_DIR=""; PILOT=""; START=1; FETCH=1

say() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,/^set -eu/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --home) HOME_DIR=${2:?}; shift 2 ;;      --binary) BINARY=${2:?}; shift 2 ;;
    --debs-dir) DEBS_DIR=${2:?}; shift 2 ;;  --import-pilot) PILOT=${2:?}; shift 2 ;;
    --no-fetch) FETCH=0; shift ;;            --no-start) START=0; shift ;;
    -h|--help) usage; exit 0 ;;              *) usage >&2; exit 2 ;;
  esac
done
[ -n "$HOME_DIR" ] && [ "$HOME_DIR" != / ] || die "bad install root"
ETC=$HOME_DIR/etc; VAR=$HOME_DIR/var; BIN=$HOME_DIR/bin; UB=$HOME_DIR/unbound

# ---------------------------------------------------------------- 0. preconditions
[ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || die "run as root: sudo $0"
if [ "${SKIP_ARCH_CHECK:-0}" != 1 ]; then
  case "$(uname -m)" in mips64|mips) ;; *) die "built for Octeon EdgeRouters (uname -m = mips64), this machine is $(uname -m)" ;; esac
fi
for c in sha256sum dpkg-deb install sed awk cmp; do command -v "$c" >/dev/null 2>&1 || die "missing command: $c"; done
[ "$FETCH" = 0 ] || command -v curl >/dev/null 2>&1 || die "missing command: curl"
probe=$HOME_DIR; while [ ! -d "$probe" ]; do probe=$(dirname "$probe"); done
avail=$(df -Pk "$probe" | awk 'NR==2 {print $4}')
[ "${avail:-0}" -ge 256000 ] || die "less than 250 MB free under $probe (${avail:-0} kB)"

# ---------------------------------------------------------------- 1. directories
mkdir -p "$BIN" "$ETC/examples" "$VAR/cache" "$HOME_DIR/systemd" "$UB/debs"
chmod 755 "$HOME_DIR" "$BIN" "$ETC" "$VAR" "$UB"

# ---------------------------------------------------------------- 2. the blocker binary
[ -n "$BINARY" ] || BINARY=$(ls -1t "$SRC"/dist/dnsmasq-*-mips-static 2>/dev/null | head -1 || true)
[ -n "$BINARY" ] && [ -f "$BINARY" ] || die "no blocker binary: place dnsmasq-*-mips-static (+ .sha256) in dist/ or pass --binary (docs/guide/building.md)"
[ -f "$BINARY.sha256" ] || die "missing $BINARY.sha256"
( cd "$(dirname "$BINARY")" && sha256sum -c "$(basename "$BINARY").sha256" >/dev/null ) || die "checksum mismatch: $BINARY"
if ! cmp -s "$BINARY" "$BIN/dnsmasq-blocker" 2>/dev/null; then
  [ -f "$BIN/dnsmasq-blocker" ] && cp -p "$BIN/dnsmasq-blocker" "$BIN/dnsmasq-blocker.prev"
  install -m 755 "$BINARY" "$BIN/dnsmasq-blocker.new" && mv -f "$BIN/dnsmasq-blocker.new" "$BIN/dnsmasq-blocker"
  say "installed $(basename "$BINARY")"
else say "blocker binary already current"; fi

# ---------------------------------------------------------------- 3. scripts (default home rewritten when --home differs)
inst_script() { sed "s|/config/user-data/localdns|$HOME_DIR|g" "$1" > "$2.new" && chmod 755 "$2.new" && mv -f "$2.new" "$2"; }
inst_script "$SRC/blocker/blocker-update.sh"   "$BIN/blocker-update.sh"
inst_script "$SRC/bin/localdns-selftest.sh"    "$BIN/localdns-selftest.sh"
inst_script "$SRC/bin/localdns-status.sh"      "$BIN/localdns-status.sh"
inst_script "$SRC/install/localdns-boot.sh"    "$BIN/localdns-boot.sh"
say "scripts installed in $BIN"

# ---------------------------------------------------------------- 4. Unbound from the pinned Debian stretch packages
while read -r sum file; do
  [ -n "$sum" ] || continue
  dest=$UB/debs/$file
  if [ ! -s "$dest" ]; then
    if [ -n "$DEBS_DIR" ] && [ -s "$DEBS_DIR/$file" ]; then cp "$DEBS_DIR/$file" "$dest"
    elif [ "$FETCH" = 1 ]; then
      path=$(awk -v f="$file" '$1 == f {print $2}' "$SRC/unbound/debs.urls"); [ -n "$path" ] || die "no URL for $file in unbound/debs.urls"
      say "downloading $file"; curl -fsS --max-time 300 -o "$dest" "http://archive.debian.org/debian/$path" || { rm -f "$dest"; die "download failed: $file"; }
    else die "missing package $file (--debs-dir or allow downloads)"; fi
  fi
  [ "$(sha256sum "$dest" | cut -d' ' -f1)" = "$sum" ] || { rm -f "$dest"; die "checksum mismatch for $file (pinned in unbound/SHA256SUMS)"; }
done < "$SRC/unbound/SHA256SUMS"
stamp=$(sha256sum "$SRC/unbound/SHA256SUMS" | cut -d' ' -f1)
if [ "$(cat "$UB/root/.stamp" 2>/dev/null)" != "$stamp" ]; then
  rm -rf "${UB:?}/root.new"; mkdir -p "$UB/root.new"
  while read -r sum file; do [ -n "$sum" ] && dpkg-deb -x "$UB/debs/$file" "$UB/root.new"; done < "$SRC/unbound/SHA256SUMS"
  echo "$stamp" > "$UB/root.new/.stamp"
  for f in usr/sbin/unbound usr/sbin/unbound-checkconf usr/bin/drill; do [ -x "$UB/root.new/$f" ] || die "package set lacks $f"; done
  rm -rf "${UB:?}/root"; mv "$UB/root.new" "$UB/root"; say "Unbound unpacked in $UB/root"
else say "Unbound already unpacked"; fi
for t in usr/bin/drill usr/sbin/unbound-checkconf; do
  sed "s|@HOME@|$HOME_DIR|g; s|@TOOL@|$t|g" "$SRC/install/wrapper.in" > "$BIN/$(basename "$t")"; chmod 755 "$BIN/$(basename "$t")"
done

# ---------------------------------------------------------------- 5. configuration: seed what is missing, follow what you never edited, keep the rest
if [ -n "$PILOT" ]; then
  say "importing from the pilot directory $PILOT"
  for f in sources.conf allow.txt extra-block.txt; do [ -f "$PILOT/$f" ] && [ ! -e "$ETC/$f" ] && cp -p "$PILOT/$f" "$ETC/$f"; done
  if [ -d "$PILOT/cache" ]; then for f in "$PILOT"/cache/*.txt; do [ -f "$f" ] && [ ! -e "$VAR/cache/$(basename "$f")" ] && cp -p "$f" "$VAR/cache/"; done; fi
  [ -f "$PILOT/blocklist.conf" ] && [ ! -e "$VAR/blocklist.conf" ] && cp -p "$PILOT/blocklist.conf" "$VAR/blocklist.conf"
fi
# A file still identical to the example shipped by the previous install was never edited: it follows the new
# version. Any other file is yours and is kept.
CONF_FILES="sources.conf allow.txt extra-block.txt localdns.conf unbound.conf blocker.conf"
untouched=" "
for f in $CONF_FILES; do
  [ -f "$ETC/$f" ] && [ -f "$ETC/examples/$f" ] && cmp -s "$ETC/$f" "$ETC/examples/$f" && untouched="$untouched$f "
done
sed "s|@HOME@|$HOME_DIR|g" "$SRC/unbound/unbound.conf.in" > "$ETC/examples/unbound.conf"
sed "s|@HOME@|$HOME_DIR|g" "$SRC/blocker/blocker.conf.in" > "$ETC/examples/blocker.conf"
for f in sources.conf allow.txt extra-block.txt localdns.conf; do cp "$SRC/blocker/$f.example" "$ETC/examples/$f"; done
for f in $CONF_FILES; do
  if [ ! -e "$ETC/$f" ]; then cp "$ETC/examples/$f" "$ETC/$f"; say "created $ETC/$f"
  elif cmp -s "$ETC/examples/$f" "$ETC/$f"; then :
  elif [[ $untouched == *" $f "* ]]; then cp "$ETC/$f" "$ETC/$f.prev"; cp "$ETC/examples/$f" "$ETC/$f"; say "updated $ETC/$f (never edited; the shipped version changed; old copy in $f.prev)"
  else say "kept your $ETC/$f (differs from the shipped example in $ETC/examples/)"; fi
done

# ---------------------------------------------------------------- 6. checks before anything starts
if [ "${SKIP_EXEC_CHECK:-0}" != 1 ]; then
  "$BIN/unbound-checkconf" "$ETC/unbound.conf" >/dev/null || die "unbound-checkconf rejected $ETC/unbound.conf"
  "$BIN/dnsmasq-blocker" --test --conf-file=/dev/null >/dev/null 2>&1 || die "the blocker binary does not run on this machine"
  say "checks passed: $("$BIN/dnsmasq-blocker" --version | head -1)"
fi

# ---------------------------------------------------------------- 7. systemd units and the boot hook
for t in "$SRC"/systemd/*.in; do
  u=$(basename "$t" .in); sed "s|@HOME@|$HOME_DIR|g" "$t" > "$HOME_DIR/systemd/$u"
  mkdir -p "$ROOT/etc/systemd/system"; install -m 644 "$HOME_DIR/systemd/$u" "$ROOT/etc/systemd/system/$u"
done
mkdir -p "$ROOT/config/scripts/post-config.d"
sed "s|@HOME@|$HOME_DIR|g" "$SRC/install/post-config-hook.in" > "$ROOT/config/scripts/post-config.d/localdns.sh"
chmod 755 "$ROOT/config/scripts/post-config.d/localdns.sh"
$SYSTEMCTL daemon-reload
say "units installed, boot hook in /config/scripts/post-config.d/localdns.sh"

# ---------------------------------------------------------------- 8. start
if [ "$START" = 1 ]; then
  $SYSTEMCTL start localdns-unbound.service
  if [ -s "$VAR/blocklist.conf" ]; then $SYSTEMCTL restart localdns-blocker.service
  else
    say "no blocklist yet: building it in the background (about 4 minutes): tail -f $VAR/last-run.log"
    $SYSTEMCTL start --no-block localdns-blocker-update.service
  fi
  $SYSTEMCTL start localdns-blocker-update.timer
fi
cat <<MSG

Installed in $HOME_DIR. Nothing in the EdgeOS configuration was changed.
  Check:    $BIN/localdns-selftest.sh
  Status:   $BIN/localdns-status.sh
  Settings: $ETC/sources.conf (blocklist URLs), allow.txt, extra-block.txt, localdns.conf
  Next:     docs/guide/deployment.md, phase B (wire the router's dnsmasq to the stack, reversibly)
MSG
