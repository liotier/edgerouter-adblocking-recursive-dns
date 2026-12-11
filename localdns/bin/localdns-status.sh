#!/bin/bash
# localdns-status.sh - one-screen status of the local DNS stack.
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}
VAR=${BLOCKER_VAR:-$HOME_DIR/var}
echo "== services"
for u in localdns-unbound localdns-blocker localdns-blocker-update.timer; do
  printf '%-34s %s\n' "$u" "$(systemctl is-active "$u" 2>&1)"
done
printf '%-34s %s\n' "localdns-blocker-update.service" "last result: $(systemctl show -p Result localdns-blocker-update.service 2>/dev/null | cut -d= -f2)"
echo; echo "== next refresh"
systemctl list-timers localdns-blocker-update.timer --no-pager 2>/dev/null | head -3
echo; echo "== blocklist"
if [ -f "$VAR/blocklist.conf" ]; then
  echo "entries: $(grep -c '^local=/' "$VAR/blocklist.conf")   overrides: $(grep -c '^server=/' "$VAR/blocklist.conf")   file date: $(date -r "$VAR/blocklist.conf" '+%F %T')"
else echo "no blocklist yet"; fi
echo "sources:"; for f in "$VAR"/cache/*.txt; do [ -e "$f" ] && printf '  %-14s %s  %s kB\n' "$(basename "$f" .txt)" "$(date -r "$f" '+%F %T')" "$(du -k "$f" | cut -f1)"; done
echo; echo "== last update run ($VAR/last-run.log)"; tail -n 12 "$VAR/last-run.log" 2>/dev/null
echo; echo "== memory"
for p in unbound dnsmasq-blocker; do
  pid=$(pgrep -x "$p" | head -1); [ -n "$pid" ] && printf '%-16s pid %-6s %s\n' "$p" "$pid" "$(grep -E 'VmRSS|VmHWM' /proc/$pid/status | tr -s ' \t' ' ' | tr '\n' ' ')"
done
free -m | sed -n 1,2p
