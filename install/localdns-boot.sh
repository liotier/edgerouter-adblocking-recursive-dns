#!/bin/bash
# localdns-boot.sh - run at every boot by /config/scripts/post-config.d/localdns.sh.
# Firmware upgrades replace /etc but keep /config, so the unit files are copied back every time.
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}
UNITS="localdns-unbound.service localdns-blocker.service localdns-blocker-update.service localdns-blocker-update.timer"
[ -d "$HOME_DIR/systemd" ] || exit 0
changed=0
for u in $UNITS; do
  [ -f "$HOME_DIR/systemd/$u" ] || continue
  cmp -s "$HOME_DIR/systemd/$u" "/etc/systemd/system/$u" || { cp "$HOME_DIR/systemd/$u" "/etc/systemd/system/$u"; changed=1; }
done
[ "$changed" = 1 ] && systemctl daemon-reload
systemctl start --no-block localdns-unbound.service localdns-blocker.service localdns-blocker-update.timer
exit 0
