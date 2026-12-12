#!/bin/bash
# install.sh - install or upgrade the local DNS stack on an Octeon EdgeRouter. Idempotent.
# It never touches the EdgeOS configuration (wiring the router's dnsmasq to the stack is a separate,
# reversible step, see docs/guide/deployment.md) and never overwrites a configuration file of yours.
#
#   sudo ./install/install.sh [options]
#     --home DIR          install root (default /config/user-data/localdns; /config survives firmware upgrades)
#     --binary FILE       blocker binary (default: newest dist/dnsmasq-*-mips-static; needs FILE.sha256)
#     --unbound FILE      Unbound tarball (default: newest dist/unbound-*-mips-static.tar.gz; needs FILE.sha256)
#     --import-pilot DIR  reuse a pilot's blocker directory: sources.conf, allow.txt, extra-block.txt, cache/, blocklist.conf
#     --no-start          install only, start nothing
#     --debs-dir, --no-fetch: accepted and ignored (the Debian stretch Unbound packages of v0.1.x are gone)
# Test hooks: ROOT=/tmp/x (prefix for /etc and /config/scripts), SYSTEMCTL=cmd, SKIP_ARCH_CHECK=1, SKIP_EXEC_CHECK=1.
set -eu
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}
ROOT=${ROOT:-}; SYSTEMCTL=${SYSTEMCTL:-systemctl}
BINARY=""; UNBOUND_TGZ=""; PILOT=""; START=1

say() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,/^set -eu/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --home) HOME_DIR=${2:?}; shift 2 ;;      --binary) BINARY=${2:?}; shift 2 ;;
    --unbound) UNBOUND_TGZ=${2:?}; shift 2 ;; --import-pilot) PILOT=${2:?}; shift 2 ;;
    --debs-dir) shift 2 ;;                   --no-fetch) shift ;;
    --no-start) START=0; shift ;;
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
for c in sha256sum install sed awk cmp tar gzip; do command -v "$c" >/dev/null 2>&1 || die "missing command: $c"; done
probe=$HOME_DIR; while [ ! -d "$probe" ]; do probe=$(dirname "$probe"); done
avail=$(df -Pk "$probe" | awk 'NR==2 {print $4}')
[ "${avail:-0}" -ge 256000 ] || die "less than 250 MB free under $probe (${avail:-0} kB)"

# ---------------------------------------------------------------- 1. directories
mkdir -p "$BIN" "$ETC/examples" "$VAR/cache" "$HOME_DIR/systemd" "$UB"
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

# ---------------------------------------------------------------- 4. Unbound: the static build (build/unbound/)
# unbound, unbound-checkconf and drill, unpacked in unbound/<name>/; unbound/current points at the one in use.
[ -n "$UNBOUND_TGZ" ] || UNBOUND_TGZ=$(ls -1t "$SRC"/dist/unbound-*-mips-static.tar.gz 2>/dev/null | head -1 || true)
[ -n "$UNBOUND_TGZ" ] && [ -f "$UNBOUND_TGZ" ] || die "no Unbound tarball: place unbound-*-mips-static.tar.gz (+ .sha256) in dist/ or pass --unbound"
[ -f "$UNBOUND_TGZ.sha256" ] || die "missing $UNBOUND_TGZ.sha256"
( cd "$(dirname "$UNBOUND_TGZ")" && sha256sum -c "$(basename "$UNBOUND_TGZ").sha256" >/dev/null ) || die "checksum mismatch: $UNBOUND_TGZ"
UB_NAME=$(basename "$UNBOUND_TGZ" .tar.gz)
UB_SUM=$(cut -d' ' -f1 "$UNBOUND_TGZ.sha256")
if [ "$(cat "$UB/$UB_NAME/.sha256" 2>/dev/null)" != "$UB_SUM" ]; then
  rm -rf "${UB:?}/$UB_NAME.new"; mkdir -p "$UB/$UB_NAME.new"
  tar -xzf "$UNBOUND_TGZ" -C "$UB/$UB_NAME.new" --strip-components=1 || die "cannot unpack $UNBOUND_TGZ"
  for f in bin/unbound bin/unbound-checkconf bin/drill; do [ -x "$UB/$UB_NAME.new/$f" ] || die "$UNBOUND_TGZ lacks $f"; done
  echo "$UB_SUM" > "$UB/$UB_NAME.new/.sha256"
  rm -rf "${UB:?}/$UB_NAME"; mv "$UB/$UB_NAME.new" "$UB/$UB_NAME"; say "Unbound unpacked in $UB/$UB_NAME"
else say "Unbound $UB_NAME already unpacked"; fi
ln -sfn "$UB_NAME" "$UB/current"
for t in unbound-checkconf drill; do ln -sfn "../unbound/current/bin/$t" "$BIN/$t"; done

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
  # restart, not start: on an upgrade the running Unbound is the previous binary
  $SYSTEMCTL restart localdns-unbound.service
  if [ -s "$VAR/blocklist.conf" ]; then $SYSTEMCTL restart localdns-blocker.service
  else
    say "no blocklist yet: building it in the background (about 4 minutes): tail -f $VAR/last-run.log"
    $SYSTEMCTL start --no-block localdns-blocker-update.service
  fi
  $SYSTEMCTL start localdns-blocker-update.timer
fi
# ---------------------------------------------------------------- 9. remove older Unbound trees, once the new one runs
# (v0.1.x ran Debian stretch's Unbound 1.6.0 from unbound/root, packages in unbound/debs). Kept if Unbound
# is not running: the previous unit may still need them.
if [ "$START" = 0 ] || $SYSTEMCTL is-active --quiet localdns-unbound.service; then
  if [ -d "$UB/root" ] || [ -d "$UB/debs" ]; then rm -rf "${UB:?}/root" "${UB:?}/debs"; say "removed the Debian stretch Unbound of v0.1.x"; fi
  for d in "$UB"/unbound-*-static; do
    [ -d "$d" ] && [ "$(basename "$d")" != "$UB_NAME" ] && { rm -rf "$d"; say "removed the older $(basename "$d")"; }
  done
else say "Unbound is not running: older Unbound trees in $UB kept"; fi

cat <<MSG

Installed in $HOME_DIR. Nothing in the EdgeOS configuration was changed.
  Check:    $BIN/localdns-selftest.sh
  Status:   $BIN/localdns-status.sh
  Settings: $ETC/sources.conf (blocklist URLs), allow.txt, extra-block.txt, localdns.conf
  Next:     docs/guide/deployment.md, phase B (wire the router's dnsmasq to the stack, reversibly)
MSG
