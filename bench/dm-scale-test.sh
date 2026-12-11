#!/bin/bash
# Throwaway dnsmasq load/lookup test. Usage: dm-scale-test.sh domains.txt [dnsmasq-binary]
DOM=${1:?usage: $0 domains.txt [dnsmasq]}; BIN=${2:-/usr/sbin/dnsmasq}
DRILL=${DRILL:-drill}; $DRILL -v >/dev/null 2>&1 || { echo "drill does not run (set DRILL=...)"; exit 1; }
PORT=5399; CONF=$(dirname "$(readlink -f "$DOM")")/blk-test.conf; LOG=/tmp/dm-test.log
N=$(wc -l < "$DOM")
echo "binary: $("$BIN" --version | head -1)"; echo "list: $N domains"; free -m | sed -n 1,2p
q() { $DRILL -p $PORT @127.0.0.1 "$1" A 2>&1 | grep -oE 'rcode: [A-Z]+|Query time: [0-9]+ msec|Error.*' | tr '\n' ' '; echo; }
for SIZE in 100000 400000 "$N"; do
  [ "$SIZE" -le "$N" ] || continue
  echo; echo "=== $SIZE entries"
  head -n "$SIZE" "$DOM" | awk '{print "local=/" $0 "/"}' > "$CONF"; : > "$LOG"
  ( ulimit -v 700000; exec nice -n 19 "$BIN" -k --user= --group= --port=$PORT --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts --conf-file="$CONF" --cache-size=150 --pid-file=/tmp/dm-test.pid --log-facility="$LOG" --log-queries ) &
  PID=$!; t0=$(date +%s); ok=0
  for _ in $(seq 1 300); do
    if ! kill -0 $PID 2>/dev/null; then echo "dnsmasq exited during load:"; tail -3 "$LOG"; break; fi
    if $DRILL -p $PORT @127.0.0.1 example.org A >/dev/null 2>&1; then ok=1; break; fi
    sleep 2
  done
  if [ $ok = 1 ]; then
    echo "ready after $(( $(date +%s) - t0 )) s"
    grep -E 'VmPeak|VmRSS|VmHWM' /proc/$PID/status | tr -s ' \t' ' ' | tr '\n' ' '; echo
    for k in 1 $((SIZE/2)) $SIZE; do n=$(sed -n "${k}p" "$DOM"); printf 'listed   line %-8s %s: ' "$k" "$n"; q "$n"; done
    for n in zz-probe-1.example.net zz-probe-2.example.org; do printf 'unlisted %s: ' "$n"; q "$n"; done
  elif kill -0 $PID 2>/dev/null; then echo "not ready after 600 s"; fi
  kill $PID 2>/dev/null; sleep 1; kill -9 $PID 2>/dev/null; wait $PID 2>/dev/null
done
rm -f "$CONF"; echo; echo finished
