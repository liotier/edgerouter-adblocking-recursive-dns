#!/bin/bash
# localdns-selftest.sh - end-to-end checks of the local DNS stack (Unbound :5335, blocker :5301).
# Exit status = number of FAILed checks. Needs working Internet access for the "resolves" checks.
#   FRONT=192.168.1.1 localdns-selftest.sh    also checks the router's own dnsmasq (wired or not)
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}
ETC=${BLOCKER_ETC:-$HOME_DIR/etc}; VAR=${BLOCKER_VAR:-$HOME_DIR/var}
[ -r "$ETC/localdns.conf" ] && . "$ETC/localdns.conf"
if [ -z "${DRILL:-}" ]; then
  if [ -x "$HOME_DIR/bin/drill" ]; then DRILL=$HOME_DIR/bin/drill; else DRILL=drill; fi
fi
UBPORT=${UNBOUND_PORT:-5335}; BLPORT=${PROBE_PORT:-5301}; FRONT=${FRONT:-}
SIGNED=${SELFTEST_SIGNED:-nlnetlabs.nl}; BOGUS=${SELFTEST_BOGUS:-sigfail.verteiltesysteme.net}
LIST=$VAR/blocklist.conf
fail=0

# ask PORT SERVER NAME -> "RCODE flags"   (-D asks for DNSSEC so that the ad flag can come back)
ask() {
  local out rc fl
  out=$($DRILL -D -p "$1" "@$2" "$3" A 2>/dev/null)
  rc=$(printf '%s\n' "$out" | grep -oE 'rcode: [A-Z]+' | head -1 | cut -d' ' -f2)
  fl=$(printf '%s\n' "$out" | sed -n 's/^;; flags: \([a-z ]*\);.*/\1/p' | head -1)
  echo "${rc:-NONE}|${fl}"
}
pass() { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fail=$((fail+1)); }
warn() { printf 'WARN  %s\n' "$*"; }
info() { printf 'INFO  %s\n' "$*"; }
expect() {  # DESCRIPTION WANTED_RCODE PORT SERVER NAME [needs-ad]
  local r rc fl
  r=$(ask "$3" "$4" "$5"); rc=${r%%|*}; fl=${r#*|}
  if [ "$rc" != "$2" ]; then bad "$1: $5 -> $rc (expected $2)"
  elif [ "${6:-}" = ad ] && [[ " $fl " != *" ad "* ]]; then bad "$1: $5 -> $rc without the ad flag"
  else pass "$1: $5 -> $rc${6:+ with ad}"; fi
}

# DRILL may be a command line (a pilot used "env LD_LIBRARY_PATH=... drill"): check that it runs, as it is used
$DRILL -v >/dev/null 2>&1 || { echo "FAIL  drill does not run (DRILL=$DRILL)"; exit 1; }

echo "== Unbound 127.0.0.1:$UBPORT"
expect "resolves and validates" NOERROR "$UBPORT" 127.0.0.1 "$SIGNED" ad
r=$(ask "$UBPORT" 127.0.0.1 "$BOGUS"); rc=${r%%|*}
case "$rc" in
  SERVFAIL) pass "bogus DNSSEC rejected: $BOGUS -> SERVFAIL" ;;
  NONE)     bad  "no answer for $BOGUS" ;;
  *)        warn "$BOGUS -> $rc (expected SERVFAIL: validation off, or the test zone is gone; set SELFTEST_BOGUS)" ;;
esac

echo "== Blocker 127.0.0.1:$BLPORT"
if [ ! -s "$LIST" ]; then
  bad "no blocklist at $LIST (run: systemctl start localdns-blocker-update.service)"
else
  n=$(grep -c '^local=/' "$LIST")
  info "blocklist: $n entries, $(date -r "$LIST" '+%F %T'), $(du -k "$LIST" | cut -f1) kB"
  expect "unlisted name passes" NOERROR "$BLPORT" 127.0.0.1 "$SIGNED" ad
  first=$(grep -m1 '^local=/' "$LIST" | sed 's|^local=/||; s|/$||')
  mid=$(sed -n "$((n/2))p" <(grep '^local=/' "$LIST") | sed 's|^local=/||; s|/$||')
  last=$(grep '^local=/' "$LIST" | tail -1 | sed 's|^local=/||; s|/$||')
  for d in "$first" "$mid" "$last"; do expect "listed name blocked" NXDOMAIN "$BLPORT" 127.0.0.1 "$d"; done
  expect "subdomain of a listed name blocked" NXDOMAIN "$BLPORT" 127.0.0.1 "x1.$mid"
  allowed=$(grep -m1 '^server=/' "$LIST" | sed 's|^server=/\([^/]*\)/.*|\1|')
  [ -n "$allowed" ] && expect "exempt name (allow list or list host) resolves" NOERROR "$BLPORT" 127.0.0.1 "$allowed"
fi

if [ -n "$FRONT" ]; then
  echo "== Router resolver $FRONT:53"
  expect "resolves and validates" NOERROR 53 "$FRONT" "$SIGNED"
  if [ -s "$LIST" ]; then
    r=$(ask 53 "$FRONT" "$first"); rc=${r%%|*}
    if [ "$rc" = NXDOMAIN ]; then pass "listed name blocked through the router: $first -> NXDOMAIN (the blocker is wired in)"
    else info "listed name through the router: $first -> $rc (the blocker is NOT wired into the router's dnsmasq yet)"; fi
  fi
fi

echo "== Processes"
for p in unbound dnsmasq-blocker; do
  pid=$(pgrep -x "$p" | head -1)
  if [ -n "$pid" ]; then info "$p pid $pid, $(grep -E 'VmRSS|VmHWM' /proc/$pid/status | tr -s ' \t' ' ' | tr '\n' ' ')"
  else bad "$p is not running"; fi
done
echo; if [ "$fail" -eq 0 ]; then echo "RESULT: all checks passed"; else echo "RESULT: $fail check(s) failed"; fi
exit "$fail"
