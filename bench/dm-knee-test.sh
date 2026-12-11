#!/bin/bash
# Where does the per-query CPU cliff of dnsmasq start, and is it user time or kernel time?
# Usage: dm-knee-test.sh domains.txt [dnsmasq]     (unlisted names only, 1000 queries per size)
DOM=${1:?usage: $0 domains.txt [dnsmasq]}; BIN=${2:-/usr/sbin/dnsmasq}
DRILL=${DRILL:-drill}; $DRILL -v >/dev/null 2>&1 || { echo "drill does not run (set DRILL=...)"; exit 1; }
PORT=5399; CONF=$(dirname "$(readlink -f "$DOM")")/blk-knee.conf
N=$(wc -l < "$DOM"); HZ=$(getconf CLK_TCK); M=1000
echo "binary: $("$BIN" --version | head -1)"
echo "list: $N domains, $M unlisted queries per size, CLK_TCK=$HZ"
echo "size      load_s  VmHWM_kB  cpu_us/q  user_us/q  sys_us/q  minflt  majflt"
pstat() { awk '{print $14, $15, $10, $12}' /proc/$1/stat; }   # utime stime minflt majflt
for SIZE in 1000 200000 400000 600000 800000 1000000 "$N"; do
  [ "$SIZE" -le "$N" ] || continue
  head -n "$SIZE" "$DOM" | awk '{print "local=/" $0 "/"}' > "$CONF"
  t0=$(date +%s)
  ( ulimit -v 700000; exec nice -n 19 "$BIN" -k --user= --group= --port=$PORT --listen-address=127.0.0.1 --bind-interfaces \
      --no-resolv --no-hosts --conf-file="$CONF" --cache-size=150 --pid-file=/tmp/dm-knee.pid --log-facility=/dev/null ) &
  PID=$!; ok=0
  for i in $(seq 1 300); do
    kill -0 $PID 2>/dev/null || { echo "$SIZE: dnsmasq exited during load"; break; }
    if $DRILL -p $PORT @127.0.0.1 example.org A >/dev/null 2>&1; then ok=1; break; fi
    sleep 1
  done
  if [ $ok = 1 ]; then
    load=$(( $(date +%s) - t0 )); sleep 2
    hwm=$(awk '/VmHWM/{print $2}' /proc/$PID/status)
    # shellcheck disable=SC2046
    set -- $(pstat $PID); u0=$1; s0=$2; f0=$3; j0=$4
    for i in $(seq 1 $M); do $DRILL -p $PORT @127.0.0.1 "u$i.zz-probe.example.net" A >/dev/null 2>&1; done
    # shellcheck disable=SC2046
    set -- $(pstat $PID); u1=$1; s1=$2; f1=$3; j1=$4
    printf "%-9s %-7s %-9s %-9s %-10s %-9s %-7s %s\n" "$SIZE" "$load" "$hwm" \
      $(( ((u1-u0)+(s1-s0))*1000000/HZ/M )) $(( (u1-u0)*1000000/HZ/M )) $(( (s1-s0)*1000000/HZ/M )) $((f1-f0)) $((j1-j0))
  fi
  kill $PID 2>/dev/null; sleep 1; kill -9 $PID 2>/dev/null; wait $PID 2>/dev/null
done
rm -f "$CONF" /tmp/dm-knee.pid; echo; echo finished
