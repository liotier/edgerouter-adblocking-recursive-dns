#!/bin/bash
# test-updater.sh - exercises localdns/blocker/blocker-update.sh against synthetic lists served on localhost.
# Needs bash, curl, python3 (for a throwaway HTTP server), flock, awk. The apply tests also need
# a native dnsmasq and drill: DNSMASQ_TEST_BIN=/path/to/dnsmasq (they are skipped otherwise).
# Usage: tests/test-updater.sh        Exit status: number of failed assertions.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
UPD=$HERE/localdns/blocker/blocker-update.sh
T=$(mktemp -d /tmp/updater-test.XXXXXX); trap 'kill $HTTP $DM 2>/dev/null; rm -rf "${T:?}"' EXIT
HTTP=""; DM=""; fails=0
ok()  { echo "ok    $*"; }
bad() { echo "FAIL  $*"; fails=$((fails+1)); }
eq()  { if [ "$2" = "$3" ]; then ok "$1 ($3)"; else bad "$1: got '$2', expected '$3'"; fi; }
PORT=$((20000 + $$ % 20000)); WEB=$T/web; mkdir -p "$WEB"

# ---- synthetic lists: A hosts 200 names + 1 upper-case name, B abp 200 names + 50 children of C's names, C plain 100 names
{ echo "# synthetic hosts file"; echo "127.0.0.1 localhost"; echo "::1 ip6-localhost"
  for i in $(seq 1 200); do echo "0.0.0.0 h$i.alpha.example"; done; echo "0.0.0.0 not_a_domain"; echo "0.0.0.0 UPPER.alpha.example"; } > "$WEB/a.txt"
{ echo "[Adblock Plus]"; echo "! synthetic abp list"
  for i in $(seq 1 200); do echo "||h$i.beta.example^"; done
  for i in $(seq 1 50); do echo "||x.p$i.gamma.example^"; done; echo "||ads.example.org^\$third-party"; echo "@@||allowed.example^"; } > "$WEB/b.txt"
{ echo "# synthetic plain list"; for i in $(seq 1 100); do echo "p$i.gamma.example"; done; } > "$WEB/c.txt"
( cd "$WEB" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 ) & HTTP=$!
for _ in $(seq 1 50); do curl -fs "http://localhost:$PORT/a.txt" -o /dev/null && break; sleep 0.2; done

H=$T/home; mkdir -p "$H/etc"
cat > "$H/etc/sources.conf" <<EOT
alpha hosts 100 http://localhost:$PORT/a.txt
beta  abp   100 http://localhost:$PORT/b.txt
beta  abp   100 http://localhost:$PORT/b-mirror-never-used.txt
gamma plain 50  http://localhost:$PORT/c.txt
EOT
echo "h5.alpha.example" > "$H/etc/allow.txt"
export LOCALDNS_HOME=$H MIN_TOTAL=50 DNSMASQ=${DNSMASQ_TEST_BIN:-true} PROBE_PORT=$((PORT+1)) PROBE_TRIES=10
# `true` as a stand-in makes `dnsmasq --test` succeed trivially when no real dnsmasq is available
run() { "$UPD" "$@" >"$T/out.txt" 2>&1; echo $?; }
L=$H/var/blocklist.conf

echo "== 1. first build"
eq "exit status" "$(run build)" 0
eq "local= entries (201 + 200 + 100 - 1 allowed; 50 children covered by a listed parent)" "$(grep -c '^local=/' "$L")" 500
eq "allow override present" "$(grep -c '^server=/h5.alpha.example/127.0.0.1#5335' "$L")" 1
eq "covered-by-parent counted" "$(grep -c '^# covered-by-parent=50' "$L")" 1
eq "invalid names and rule modifiers rejected (not_a_domain, localhost, abp lines with modifiers)" "$(grep -c 'not_a_domain\|localhost\|ads.example.org' "$L")" 0
eq "upper case folded" "$(grep -c '^local=/upper.alpha.example/' "$L")" 1
eq "mirror never fetched when the first URL works" "$(grep -c 'never-used' "$T/out.txt")" 0

echo "== 2. rerun: unchanged"
eq "exit status" "$(run build)" 0
eq "reports unchanged" "$(grep -c 'blocklist unchanged' "$T/out.txt")" 1

echo "== 3. truncated download is rejected, cached copy used"
head -5 "$WEB/c.txt" > "$WEB/c.new"; mv "$WEB/c.txt" "$WEB/c.full"; mv "$WEB/c.new" "$WEB/c.txt"
eq "exit status" "$(run build)" 0
eq "download rejected" "$(grep -c 'REJECTED download' "$T/out.txt")" 1
eq "list intact" "$(grep -c '^local=/' "$L")" 500
mv "$WEB/c.full" "$WEB/c.txt"

echo "== 4. HTML error page is rejected"
echo "<html><body>429 Too Many Requests</body></html>" > "$WEB/a.html"; cp "$WEB/a.txt" "$WEB/a.keep"; cp "$WEB/a.html" "$WEB/a.txt"
eq "exit status" "$(run build)" 0
eq "list intact" "$(grep -c '^local=/' "$L")" 500
mv "$WEB/a.keep" "$WEB/a.txt"

echo "== 5. all sources unreachable: stale caches keep the list"
kill $HTTP; wait $HTTP 2>/dev/null; HTTP=""
eq "exit status" "$(run build)" 0
eq "stale reported" "$(grep -c 'STALE' "$T/out.txt")" 3
eq "list intact" "$(grep -c '^local=/' "$L")" 500

echo "== 6. a list that shrinks too much is refused"
cp "$H/etc/sources.conf" "$T/sources.keep"; grep -v '^alpha\|^beta' "$T/sources.keep" > "$H/etc/sources.conf"
eq "exit status" "$(run build)" 1
eq "refusal logged" "$(grep -c 'REFUSED: list shrinks' "$T/out.txt")" 1
eq "previous list kept" "$(grep -c '^local=/' "$L")" 500
eq "caches of removed sources survive a refused run" "$(ls "$H/var/cache" | wc -l)" 3
cp "$T/sources.keep" "$H/etc/sources.conf"

echo "== 7. bad configuration"
cp "$H/etc/sources.conf" "$T/sources.keep"; echo "broken hosts 10" >> "$H/etc/sources.conf"
eq "missing url -> exit 2" "$(run build)" 2
cp "$T/sources.keep" "$H/etc/sources.conf"
eq "unknown option -> exit 2" "$(run frobnicate)" 2

if [ -n "${DNSMASQ_TEST_BIN:-}" ] && command -v drill >/dev/null 2>&1; then
  echo "== 8. apply mode with a real dnsmasq as the blocker stand-in"
  ( cd "$WEB" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 ) & HTTP=$!
  sleep 0.5
  cat > "$T/restart.sh" <<EOT
#!/bin/bash
[ -f $T/dm.pid ] && kill \$(cat $T/dm.pid) 2>/dev/null; sleep 0.5
$DNSMASQ_TEST_BIN -k --port=$((PORT+1)) --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts --cache-size=0 --conf-file=$L --pid-file=$T/dm.pid --user=\$(id -un) 2>/dev/null &
EOT
  chmod +x "$T/restart.sh"; export RESTART_CMD=$T/restart.sh
  rm -f "$L" "$H/var/inputs.sha256"   # no list yet: apply must install it and start the blocker
  eq "apply exit status" "$(run apply --force)" 0
  eq "applied" "$(grep -c 'applied: blocker restarted' "$T/out.txt")" 1
  DM=$(cat "$T/dm.pid" 2>/dev/null)
  first=$(grep -m1 '^local=/' "$L" | sed 's|^local=/||; s|/$||')
  eq "blocker answers NXDOMAIN for a listed name" "$(drill -p $((PORT+1)) @127.0.0.1 "$first" A 2>/dev/null | grep -oE 'rcode: [A-Z]+')" "rcode: NXDOMAIN"
  eq "second apply: nothing to do" "$(run apply; grep -c 'nothing to do' "$T/out.txt")" "0
1"
  # a changed source -> new list -> restart -> rollback when the restart fails
  { cat "$WEB/c.txt"; echo "newone.gamma.example"; } > "$WEB/c.new"; mv "$WEB/c.new" "$WEB/c.txt"
  export RESTART_CMD=false
  eq "failed restart -> exit 3" "$(run apply)" 3
  eq "rollback logged" "$(grep -c 'APPLY FAILED: restoring previous list' "$T/out.txt")" 1
  eq "previous list restored" "$(grep -c '^local=/' "$L")" 500
else
  echo "skip  apply tests (set DNSMASQ_TEST_BIN and install drill)"
fi
echo "== 9. a source removed from sources.conf leaves the list and the cache after a successful run"
[ -n "$HTTP" ] || { ( cd "$WEB" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1 ) & HTTP=$!; sleep 0.5; }
grep -v '^alpha' "$T/sources.keep" > "$H/etc/sources.conf"
eq "exit status (shrink limit lifted)" "$(MAX_SHRINK_PCT=100 run build)" 0
eq "alpha cache pruned" "$(find "$H/var/cache" -name 'alpha*' | wc -l | tr -d ' ')" 0
eq "alpha names gone from the list (the allow.txt override line stays)" "$(grep -c '^local=/.*alpha.example' "$L")" 0
echo; [ "$fails" -eq 0 ] && echo "ALL PASSED" || echo "$fails FAILED"; exit "$fails"
