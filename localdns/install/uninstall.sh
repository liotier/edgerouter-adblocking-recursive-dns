#!/bin/bash
# uninstall.sh - stop and remove the local DNS stack. Keeps your configuration and state unless --purge.
#   sudo ./install/uninstall.sh [--purge] [--yes] [--home DIR]
# FIRST remove the EdgeOS wiring (docs/guide/deployment.md, "Rolling back"): the router's dnsmasq must no longer
# point at 127.0.0.1#5301 and 127.0.0.1#5335, which this script stops.
set -eu
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}; ROOT=${ROOT:-}; SYSTEMCTL=${SYSTEMCTL:-systemctl}
PURGE=0; YES=0
while [ $# -gt 0 ]; do
  case "$1" in --purge) PURGE=1; shift ;; --yes) YES=1; shift ;; --home) HOME_DIR=${2:?}; shift 2 ;;
    *) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;; esac
done
[ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
if [ "$YES" != 1 ]; then
  printf 'Have you removed the server=127.0.0.1#5301 / #5335 options from the EdgeOS configuration and committed? [y/N] '
  read -r a; case "$a" in y|Y) ;; *) echo "aborted"; exit 1 ;; esac
fi
$SYSTEMCTL stop localdns-blocker-update.timer localdns-blocker-update.service localdns-blocker.service localdns-unbound.service 2>/dev/null || true
$SYSTEMCTL disable localdns-blocker-update.timer localdns-blocker.service localdns-unbound.service 2>/dev/null || true
for u in localdns-unbound.service localdns-blocker.service localdns-blocker-update.service localdns-blocker-update.timer; do rm -f "$ROOT/etc/systemd/system/$u"; done
rm -f "$ROOT/config/scripts/post-config.d/localdns.sh"
$SYSTEMCTL daemon-reload
if [ "$PURGE" = 1 ]; then
  # purge only a directory that holds this install (marker file), never a bare variable
  [ -f "${HOME_DIR:?}/bin/blocker-update.sh" ] || { echo "$HOME_DIR does not look like an install; not purging" >&2; exit 1; }
  rm -rf "${HOME_DIR:?}"; echo "removed units, boot hook and $HOME_DIR"
else echo "removed units and boot hook; kept $HOME_DIR (your settings in etc/, state in var/); --purge deletes it"; fi
