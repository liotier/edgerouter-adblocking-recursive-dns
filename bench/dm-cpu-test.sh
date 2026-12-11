#!/bin/bash
# Per-query CPU cost of a throwaway dnsmasq against list sizes. Usage: dm-cpu-test.sh domains.txt [dnsmasq]
DOM=${1:?usage: $0 domains.txt [dnsmasq]}; BIN=${2:-/usr/sbin/dnsmasq}
DRILL=${DRILL:-drill}; $DRILL -v >/dev/null 2>&1 || { echo "drill does not run (set DRILL=...)"; exit 1; }
PORT=5399; CONF=$(dirname "$(readlink -f "$DOM")")/blk-test.conf; LOG=/tmp/dm-test.log
N=$(wc -l < "$DOM"); HZ=$(getconf CLK_TCK); M=1000
echo "binary: $("$BIN" --version | head -1)"; echo "list: $N domains, ${M} queries per series, CLK_TCK=$HZ"
ticks() { awk '{print $14+$15}' /proc/$1/stat; }
series() { # $1 = label, rest = names on stdin
  local t0 c0 c1 t1 cnt=0
  c0=$(ticks $PID); t0=$(date +%s%N)
  while read -r n; do $DRILL -p $PORT @127.0.0.1 "$n" A >/dev/null 2>&1; cnt=$((cnt+1)); done
  t1=$(date +%s%N); c1=$(ticks $PID)
  echo "$1: $cnt queries, dnsmasq CPU $(( (c1-c0)*1000/HZ )) ms total = $(( (c1-c0)*1000000/HZ/cnt )) us/query, wall $(( (t1-t0)/1000000 )) ms"
}
for SIZE in 1000 400000 "$N"; do
  [ "$SIZE" -le "$N" ] || continue
  echo; echo "=== $SIZE entries"
  head -n "$SIZE" "$DOM" | awk '{print "local=/" $0 "/"}' > "$CONF"; : > "$LOG"
  ( ulimit -v 700000; exec nice -n 19 "$BIN" -k --user= --group= --port=$PORT --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts --conf-file="$CONF" --cache-size=150 --pid-file=/tmp/dm-test.pid --log-facility=/dev/null ) &
  PID=$!; ok=0
  for i in $(seq 1 300); do
    kill -0 $PID 2>/dev/null || { echo "dnsmasq exited during load"; break; }
    if $DRILL -p $PORT @127.0.0.1 example.org A >/dev/null 2>&1; then ok=1; break; fi
    sleep 2
  done
  if [ $ok = 1 ]; then
    c0=$(ticks $PID); sleep 5; c1=$(ticks $PID); echo "idle CPU over 5 s: $(( (c1-c0)*1000/HZ )) ms"
    for i in $(seq 1 $M); do echo "u$i.zz-probe.example.net"; done | series "unlisted"
    awk -v s=$((SIZE/M)) 'NR%s==0' <(head -n "$SIZE" "$DOM") | head -n $M | series "listed  "
  fi
  kill $PID 2>/dev/null; sleep 1; kill -9 $PID 2>/dev/null; wait $PID 2>/dev/null
done
rm -f "$CONF"; echo; echo finished
