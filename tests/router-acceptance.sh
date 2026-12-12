#!/bin/bash
# router-acceptance.sh - acceptance test of a localdns release ON THE ROUTER (EdgeRouter, EdgeOS 3.x):
# phase A of docs/guide/deployment.md, automated and checked. Not run by CI or `make test`.
#
# What it changes: it installs the stack with install.sh under /config/user-data/localdns (units in
# /etc/systemd/system, a boot hook in /config/scripts/post-config.d/localdns.sh) and starts Unbound on
# 127.0.0.1:5335 and the blocker on 127.0.0.1:5301. Nothing uses them before phase B: the EdgeOS
# configuration is not touched, the LAN keeps resolving as before, and the script checks that too.
# Files: /config/user-data/localdns-kit/<tag>/ (downloads, kit, benchmark results) and a report
# /config/user-data/localdns-kit/acceptance-<date>.txt to paste back.
# Undo: /config/user-data/localdns-kit/<tag>/kit/localdns/install/uninstall.sh [--purge]
#
#   sudo -i; bash router-acceptance.sh [options]       (about 25 minutes; see "Running it" below)
#     --fetch-only   download and verify the release, install nothing
#     --check-only   no download, no install, no updater run: check the installed stack again, and
#                    the result of the last updater run (after the first 04:xx timer run, for example)
#     --from DIR     take the kit archive and the release files from DIR instead of downloading them
#     --no-update    do not run the blocklist updater by hand, judge its last run instead (it still
#                    waits for a first build)
#     --no-bench     skip both CPU benchmarks (about 12 minutes)
#     --no-stock     skip only the benchmark of the EdgeOS dnsmasq on the same list
#     --pilot DIR    pilot blocker directory to import (default: /config/user-data/blocker if present)
#     --front ADDR   the router's own resolver, queried read-only (default 192.168.1.1; --front "" skips)
# Environment: TAG (default v0.1.1); KIT_COMMIT, the commit the kit is taken from. By default: for v0.1.0 the
# commit it was built from (pinned below); for another tag, the tag itself (the commit is read from GitHub's
# archive). A later commit tests the release's binary with a corrected kit, provided that commit still
# records the same binary checksum (checked).
# Running it: under nohup, so that a dropped SSH session does not stop it half-way:
#   nohup bash router-acceptance.sh > /config/user-data/localdns-kit/acceptance.out 2>&1 &
#   tail -f /config/user-data/localdns-kit/acceptance.out          (Ctrl-C stops tail, not the test)
# Test hooks: SKIP_ARCH_CHECK=1, KIT_BASE=DIR (instead of /config/user-data/localdns-kit), LOCALDNS_HOME=DIR.
set -u
export LC_ALL=C

REPO=${REPO:-liotier/edgerouter-adblocking-recursive-dns}
TAG=${TAG:-v0.1.1}
case "$TAG" in v0.1.0) kc=091d45d27e44a13645809534a166602c3ef6daf4 ;; *) kc= ;; esac
KIT_COMMIT=${KIT_COMMIT:-$kc}
RELEASE_DAY=20261211                      # a clock before this date is certainly wrong
BASE=${KIT_BASE:-/config/user-data/localdns-kit}
WORK=$BASE/$TAG; DL=$WORK/download; KIT=$WORK/kit; BENCH=$WORK/bench
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}; LIST=$HOME_DIR/var/blocklist.conf
STOCK=/usr/sbin/dnsmasq; CPU_LIMIT_US=1000
# The kit's scripts read variables (DRILL, LOCALDNS_HOME, MIN_TOTAL...). They run here as systemd runs them, with
# an empty environment and systemd's PATH, so that a setting left in the caller's shell cannot change the test
# (2026-12-11: a pilot's DRILL in root's shell made the self-test look for a drill that was not there).
KIT_VARS='LOCALDNS_HOME|BLOCKER_ETC|BLOCKER_VAR|DRILL|UNBOUND_PORT|PROBE_PORT|PROBE_TRIES|SELFTEST_[A-Z]+|FRONT|UPSTREAM|MIN_TOTAL|MAX_TOTAL|MAX_SHRINK_PCT|MAX_GROW_PCT|CURL|DNSMASQ|RESTART_CMD|FORCE|ROOT|SYSTEMCTL|SKIP_ARCH_CHECK|SKIP_EXEC_CHECK'
CLEAN=(env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin "LOCALDNS_HOME=$HOME_DIR")
for v in http_proxy https_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY; do [ -n "${!v:-}" ] && CLEAN+=("$v=${!v}"); done
MODE=full; FROM=""; DO_UPDATE=1; DO_BENCH=1; DO_STOCK=1; PILOT=""; FRONT=192.168.1.1

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --fetch-only) MODE=fetch; shift ;;   --check-only) MODE=check; shift ;;
    --no-update) DO_UPDATE=0; shift ;;   --no-bench) DO_BENCH=0; shift ;;   --no-stock) DO_STOCK=0; shift ;;
    --from|--pilot|--front)
      [ $# -ge 2 ] || { usage >&2; exit 2; }
      case "$1" in --from) FROM=$2 ;; --pilot) PILOT=$2 ;; --front) FRONT=$2 ;; esac
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

npass=0; nwarn=0; nfail=0
pass() { printf 'PASS  %s\n' "$*"; npass=$((npass+1)); }
warn() { printf 'WARN  %s\n' "$*"; nwarn=$((nwarn+1)); }
bad()  { printf 'FAIL  %s\n' "$*"; nfail=$((nfail+1)); }
info() { printf 'INFO  %s\n' "$*"; }
step() { printf '\n== %s   [%s]\n' "$*" "$(date '+%F %T')"; }
indent() { sed 's/^/      /'; }
# EdgeOS keeps no systemd journal, and its syslog writes only notice and above to /var/log/messages
# (rsyslog: "*.notice;local7.debug"; read 2026-12-12): show unit states and the daemons' recent warnings.
unit_diag() {
  systemctl status --no-pager "$@" 2>/dev/null | head -n 15
  grep -E 'unbound|dnsmasq' /var/log/messages 2>/dev/null | tail -n 15
}
abort() { bad "$*"; printf '\nSTOPPED: %s\n' "$*"; summary; exit 1; }

# PATTERN (extended regex on the command name) -> "pid user command line", one line per process
procs() {
  local d c
  for d in /proc/[0-9]*; do
    c=$(cat "$d/comm" 2>/dev/null) || continue
    [[ $c =~ $1 ]] || continue
    printf '%s %s %s\n' "${d#/proc/}" "$(stat -c %U "$d" 2>/dev/null)" "$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)"
  done
}
# is a UDP port bound, on any address ? (the port is the last 4 hex digits of local_address)
port_used() { awk -v p="$(printf ':%04X' "$1")" 'FNR > 1 && substr($2, length($2) - 4) == p { f = 1 } END { exit !f }' /proc/net/udp /proc/net/udp6 2>/dev/null; }
# the EdgeOS dnsmasq: its configuration (hashed, never printed: it can hold host names) and its wiring
lan_conf_hash() { cat /etc/dnsmasq.conf /etc/dnsmasq.d/* 2>/dev/null | sha256sum | cut -d' ' -f1; }
wired() { grep -sqE '^server=127\.0\.0\.1#53(01|35)' /etc/dnsmasq.conf /etc/dnsmasq.d/*; }
unit_pid() { systemctl show -p MainPID "$1" 2>/dev/null | cut -d= -f2; }
ids_of() { awk '/^Uid:/ {u = $2" "$3" "$4" "$5} /^Gid:/ {g = $2" "$3" "$4" "$5} END {print u " / " g}' "/proc/$1/status" 2>/dev/null; }
mem_of() { grep -E '^(VmRSS|VmHWM):' "/proc/$1/status" 2>/dev/null | tr -s ' \t' ' ' | tr '\n' ' '; }
# a benchmark dnsmasq left behind by an interrupted run (it ignores SIGHUP: that means "reload" to dnsmasq)
kill_bench() {
  local d
  for d in /proc/[0-9]*; do
    tr '\0' ' ' < "$d/cmdline" 2>/dev/null | grep -q 'pid-file=/tmp/dm-knee.pid' && kill "${d#/proc/}" 2>/dev/null
  done
  rm -f "$BENCH/domains.txt" "$BENCH/blk-knee.conf"
}
# rows of a dm-knee-test.sh table: "size load_s VmHWM_kB cpu_us/q user_us/q sys_us/q minflt majflt"
rows() { awk 'NF == 8 && $1 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/' "$1" 2>/dev/null; }

# LastTriggerUSec as epoch seconds. systemd 232 prints this timestamp as a time span since the epoch
# ("56y 11month 1w 3d 8h 1min 12.215494s" on the ER-6P, 2026-12-12, for 04:31:12 CET); later versions print
# a date. Units as in systemd's time-util.h (a year is 365.25 days, a month 30.44). Empty if neither parses.
fired_at() {
  local s
  if s=$(printf '%s\n' "$1" | awk '{
        t = 0
        for (i = 1; i <= NF; i++) {
          v = $i; u = $i; sub(/[a-z]+$/, "", v); sub(/^[0-9.]+/, "", u)
          if (v !~ /^[0-9.]+$/) exit 1
          if (u == "y") m = 31557600; else if (u == "month") m = 2629800; else if (u == "w") m = 604800
          else if (u == "d") m = 86400; else if (u == "h") m = 3600; else if (u == "min") m = 60
          else if (u == "s") m = 1; else if (u == "ms") m = 0.001; else if (u == "us") m = 0.000001
          else exit 1
          t += v * m
        }
        printf "%d\n", t }') && [ -n "$s" ]; then echo "$s"; return; fi
  case "$1" in *[0-9]-[0-9]*) date -d "$1" +%s 2>/dev/null ;; esac
}

# The updater's last run: its unit result and the last line of its log. SYSTEMCTL_EXIT is empty in check mode.
judge_update() {
  local rc=$1 res last log=$HOME_DIR/var/last-run.log
  res=$(systemctl show -p Result localdns-blocker-update.service 2>/dev/null | cut -d= -f2)
  info "unit result: ${res:-unknown}${rc:+, systemctl exit $rc}; log written $(date -r "$log" '+%F %T' 2>/dev/null || echo never)"
  tail -n 15 "$log" 2>/dev/null | indent
  last=$(tail -n 1 "$log" 2>/dev/null)
  case "$last" in
    *"applied: blocker restarted and answering"*|*"blocklist unchanged"*|*"nothing to do"*)
      if [ "${rc:-0}" = 0 ] && [ "$res" = success ]; then pass "updater: ${last#* * }"
      else bad "updater: unit result ${res:-unknown}${rc:+, systemctl exit $rc}, after: $last"; fi ;;
    *) bad "updater: ${last:-no log} (the previous list, if any, stays in service)" ;;
  esac
}

summary() {
  step "Summary"
  if [ -s "$BENCH/release.txt" ]; then
    # in check mode, or with --no-bench, this is the table of an earlier run: say when it was measured
    echo "CPU per query for an unlisted name, us (daemon user+system time over 1,000 queries; measured $(date -r "$BENCH/release.txt" '+%F %T' 2>/dev/null || echo '(date unknown)')):"
    printf '  %-10s %12s %16s\n' entries "EdgeOS 2.85" "release binary"
    rows "$BENCH/release.txt" | while read -r size _ _ cpu _; do
      s=$(rows "$BENCH/stock.txt" | awk -v n="$size" '$1 == n {print $4}')
      printf '  %-10s %12s %16s\n' "$size" "${s:--}" "$cpu"
    done
  fi
  printf '\nPASS %d   WARN %d   FAIL %d\n' "$npass" "$nwarn" "$nfail"
  if [ "$nfail" = 0 ] && [ "${COMPLETE:-0}" = 1 ]; then
    if [ "$MODE" = fetch ]; then echo "RESULT: release downloaded and verified; nothing installed"
    else echo "RESULT: ACCEPTED - the release works on this router (on loopback; the LAN does not use it yet)"; fi
  else echo "RESULT: NOT ACCEPTED - see the FAIL lines"; fi
  if [ "${INSTALLED:-0}" = 1 ]; then
    cat <<EOF

Undo (the LAN is not affected either way; the uninstaller asks whether the EdgeOS wiring was removed:
before phase B there is none, answer y):
  $KIT/localdns/install/uninstall.sh            stops and removes the units and the boot hook, keeps $HOME_DIR
  $KIT/localdns/install/uninstall.sh --purge    also deletes $HOME_DIR
Next: let the 04:xx timer run once unattended, run this script again with --check-only, then phase B
(docs/guide/deployment.md). Paste the report named below into the project session.
EOF
  fi
  echo "Report: $REPORT"
}

main() {
  trap kill_bench EXIT
  trap 'exit 130' INT TERM HUP
  if [ "$MODE" = check ]; then
    # check mode fetches and installs nothing: name the kit the last full run installed, if it recorded one
    ik=$(cat "$WORK/installed-kit" 2>/dev/null)
    echo "localdns acceptance test: release $TAG, installed kit ${ik:-not recorded (installed before this script recorded it)}, mode check"
  else echo "localdns acceptance test: release $TAG, kit ${KIT_COMMIT:-?}, mode $MODE"; fi

  # ------------------------------------------------------------------ 0. preconditions (read-only)
  step "0. Preconditions (read-only)"
  info "$(date '+%F %T %Z'); $(uname -srm)"
  [ -r /opt/vyatta/etc/version ] && info "$(head -1 /opt/vyatta/etc/version)"
  [ "$(id -u)" = 0 ] || abort "run as root (sudo -i first)"
  if [ "${SKIP_ARCH_CHECK:-0}" != 1 ]; then
    case "$(uname -m)" in
      mips64|mips) pass "architecture: $(uname -m) kernel, $(dpkg --print-architecture 2>/dev/null) userland" ;;
      *) abort "this is not an Octeon EdgeRouter (uname -m = $(uname -m))" ;;
    esac
  fi
  if [ "$(date +%Y%m%d)" -ge "$RELEASE_DAY" ]; then pass "clock plausible ($(date +%F))"
  else abort "the clock says $(date +%F), before the release: fix NTP first (TLS and DNSSEC both need the right time)"; fi
  mkdir -p "$BASE" || abort "cannot create $BASE"
  avail=$(df -Pk "$BASE" | awk 'NR == 2 {print $4}'); mem=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
  if [ "$MODE" = full ]; then
    if [ "${avail:-0}" -ge 300000 ]; then pass "free space under /config: $((avail / 1024)) MB"
    else abort "less than 300 MB free under /config ($((${avail:-0} / 1024)) MB)"; fi
  else info "free space under /config: $((${avail:-0} / 1024)) MB"; fi
  if [ "${mem:-0}" -ge 300000 ]; then info "memory available: $((mem / 1024)) MB"
  else warn "only $((${mem:-0} / 1024)) MB of memory available (the stack and one benchmark need about 150 MB)"; fi

  inherited=$(env | grep -oE "^($KIT_VARS)=" | tr -d '=' | sort -u | tr '\n' ' ')
  [ -n "$inherited" ] && info "set in your shell and read by the kit's scripts: ${inherited% }; this test runs them without (as systemd does)"
  lan_procs_before=$(procs '^dnsmasq$'); lan_hash_before=$(lan_conf_hash)
  info "dnsmasq processes now (the EdgeOS one runs as user dnsmasq; its configuration has sha256 ${lan_hash_before:0:16}...):"
  printf '%s\n' "${lan_procs_before:-(none)}" | indent
  if wired; then
    info "the router's dnsmasq forwards to 127.0.0.1#5301/#5335 (phase B is done)"
    [ "$MODE" = full ] && abort "the stack is already wired: an install would restart the blocker under the LAN; use --check-only"
  fi
  if [ "$MODE" = full ]; then
    conflict=0
    for pu in 5335:localdns-unbound 5301:localdns-blocker 5399:; do
      port=${pu%%:*}; unit=${pu#*:}
      if ! port_used "$port"; then info "port $port: free"
      elif [ -n "$unit" ] && systemctl is-active --quiet "$unit"; then info "port $port: held by $unit (an earlier install, upgraded in place)"
      else bad "port $port is held by another process"; conflict=1; fi
    done
    if [ "$conflict" = 1 ]; then
      echo "Processes that may hold them (a pilot ?):"; procs 'unbound|dnsmasq' | indent
      abort "stop those processes by hand (kill PID), after checking each command line; never the EdgeOS dnsmasq (user dnsmasq)"
    fi
  fi

  # ------------------------------------------------------------------ 1. kit and release files
  if [ "$MODE" != check ]; then
    step "1. Kit (repository at ${KIT_COMMIT:-tag $TAG}) and release files ($TAG)"
    mkdir -p "$DL" || abort "cannot create $DL"
    [ -n "$FROM" ] || command -v curl >/dev/null 2>&1 || abort "curl is missing: use --from DIR"
    ref=${KIT_COMMIT:-$TAG}; kitar=kit-$ref.tar.gz
    if [ -z "$KIT_COMMIT" ]; then url=https://github.com/$REPO/archive/refs/tags/$TAG.tar.gz
    else url=https://github.com/$REPO/archive/$KIT_COMMIT.tar.gz; fi
    if [ -n "$FROM" ]; then
      f=$(ls -1 "$FROM"/*"$ref"*.tar.gz 2>/dev/null | head -1)
      [ -n "$f" ] || abort "no archive named *$ref*.tar.gz in $FROM"
      cp "$f" "$DL/$kitar" || abort "cannot copy $f"
    else
      curl -fsSL --retry 3 --connect-timeout 20 --max-time 900 -o "$DL/$kitar.part" "$url" \
        && mv -f "$DL/$kitar.part" "$DL/$kitar" || abort "download failed: $url (try --from DIR, see the header)"
    fi
    # GitHub writes the commit into the archive's pax header ("comment=<sha>"): the kit is the release's commit
    got=$(gzip -dc "$DL/$kitar" 2>/dev/null | head -c 4096 | tr -c 'a-z0-9=' '\n' | sed -n 's/^comment=\([0-9a-f]\{40\}\)$/\1/p' | head -1)
    if [ -z "$KIT_COMMIT" ] && [ -n "$got" ]; then KIT_COMMIT=$got; pass "kit archive is tag $TAG, commit $KIT_COMMIT"
    elif [ -n "$got" ] && [ "$got" = "$KIT_COMMIT" ]; then pass "kit archive is commit $KIT_COMMIT"
    else abort "kit archive is commit '${got:-unknown}', expected ${KIT_COMMIT:-the commit of tag $TAG}"; fi
    rm -rf "${WORK:?}/unpack" "${WORK:?}/kit"; mkdir -p "$WORK/unpack"
    tar -xzf "$DL/$kitar" -C "$WORK/unpack" || abort "cannot unpack $kitar"
    top=$(ls -d "$WORK"/unpack/*/ 2>/dev/null | head -1); top=${top%/}
    [ -n "$top" ] && [ -f "$top/localdns/install/install.sh" ] || abort "the archive holds no localdns/install/install.sh"
    mv "$top" "$KIT" && rmdir "$WORK/unpack" || abort "cannot move the kit to $KIT"
    chmod -R go-w "$KIT"     # GitHub archives carry 664/775 modes, which tar keeps when run as root
    info "kit unpacked in $KIT"

    BIN_NAME=""
    for s in "$KIT"/localdns/dist/*.sha256; do
      [ -f "$s" ] || abort "the kit has no localdns/dist/*.sha256"
      f=$(awk '{print $2}' "$s"); f=${f#\*}
      for n in "$f" "$f.sha256"; do
        if [ -n "$FROM" ]; then cp "$FROM/$n" "$DL/$n" || abort "missing in $FROM: $n"
        else
          curl -fsSL --retry 3 --connect-timeout 20 --max-time 900 -o "$DL/$n.part" \
            "https://github.com/$REPO/releases/download/$TAG/$n" && mv -f "$DL/$n.part" "$DL/$n" || abort "download failed: $n"
        fi
      done
      if ( cd "$DL" && sha256sum -c "$f.sha256" >/dev/null 2>&1 ); then pass "$f: matches its .sha256 ($(cut -c1-16 "$DL/$f.sha256")...)"
      else abort "checksum mismatch: $f"; fi
      if cmp -s "$DL/$f.sha256" "$s"; then pass "$f.sha256 of the release = the one committed at ${KIT_COMMIT:0:7}"
      else abort "$f.sha256 of the release differs from the committed one"; fi
      case "$f" in *-mips-static) BIN_NAME=$f ;; esac
      cp "$DL/$f" "$KIT/localdns/dist/" || abort "cannot stage $f"     # install.sh takes its files from dist/
    done
    [ -n "$BIN_NAME" ] || abort "the release has no *-mips-static binary"
    if [ "$MODE" = fetch ]; then COMPLETE=1; summary; return; fi
  else
    INSTALLED=1
    BIN_NAME=$(basename "$(ls -1 "$KIT"/localdns/dist/dnsmasq-*-mips-static.sha256 2>/dev/null | head -1)" .sha256)
  fi

  # ------------------------------------------------------------------ 2. install
  if [ "$MODE" = full ]; then
    step "2. Install (install.sh; the EdgeOS configuration is not touched)"
    if [ -z "$PILOT" ] && [ -d /config/user-data/blocker ]; then PILOT=/config/user-data/blocker; fi
    args=()
    [ -n "$PILOT" ] && args+=(--import-pilot "$PILOT")
    info "running: $KIT/localdns/install/install.sh ${args[*]:-}"
    INSTALLED=1
    if "${CLEAN[@]}" "$KIT/localdns/install/install.sh" ${args[@]+"${args[@]}"} 2>&1 | indent; [ "${PIPESTATUS[0]}" = 0 ]; then
      pass "install.sh completed"
      echo "$KIT_COMMIT, installed $(date '+%F %T')" > "$WORK/installed-kit"
    else
      unit_diag localdns-unbound localdns-blocker | indent
      abort "install.sh failed (its last lines above say why)"
    fi
  fi

  # ------------------------------------------------------------------ 3. the updater
  if [ "$MODE" = full ] && { [ "$DO_UPDATE" = 1 ] || [ ! -s "$LIST" ]; }; then
    step "3. One run of the blocklist updater (the daily timer's path; a few minutes at nice 19)"
    [ -s "$LIST" ] || info "no blocklist yet: waiting for the first build that install.sh started"
    t0=$(date +%s)
    systemctl start localdns-blocker-update.service; rc=$?
    info "took $(( $(date +%s) - t0 )) s"
    judge_update "$rc"
  elif [ "$MODE" != fetch ]; then
    step "3. The last run of the blocklist updater (this run starts none)"
    lt=$(systemctl show -p LastTriggerUSec localdns-blocker-update.timer 2>/dev/null | cut -d= -f2)
    case "$lt" in
      ""|n/a|0) warn "the daily timer has not fired yet: the run below was started by hand or by the installer" ;;
      *) when=$(fired_at "$lt")
         if [ -n "$when" ]; then
           age=$(( $(date +%s) - when ))
           info "the daily timer last fired $(( age / 3600 )) h $(( age % 3600 / 60 )) min ago ($(date -d "@$when" '+%F %T' 2>/dev/null || echo "epoch $when"))"
           # 04:20 plus up to 30 min each day: a gap over 26 h means a missed run
           [ "$age" -gt $(( 26 * 3600 )) ] && warn "the daily timer has not fired for more than 26 h"
         else info "the daily timer last fired: $lt"; fi ;;
    esac
    judge_update ""
  fi

  # ------------------------------------------------------------------ 4. services, identity, persistence
  step "4. Services, privileges, persistence, binary"
  for u in localdns-unbound localdns-blocker; do
    st=$(systemctl is-active "$u" 2>/dev/null)
    if [ "$st" != active ]; then
      bad "$u is ${st:-unknown}"; unit_diag "$u" | indent; continue
    fi
    pid=$(unit_pid "$u"); ids=$(ids_of "$pid")
    if [ "$ids" = "65534 65534 65534 65534 / 65534 65534 65534 65534" ]; then
      pass "$u: active, pid $pid, runs as nobody:nogroup (uid and gid 65534)"
    else bad "$u: pid $pid runs with uid / gid '$ids', expected 65534 (nobody:nogroup)"; fi
  done
  if [ "$(systemctl is-active localdns-blocker-update.timer 2>/dev/null)" = active ]; then
    pass "daily refresh timer active"; systemctl list-timers localdns-blocker-update.timer --no-pager 2>/dev/null | sed -n 2p | indent
  else bad "localdns-blocker-update.timer is not active"; fi
  if [ -x /config/scripts/post-config.d/localdns.sh ]; then pass "boot hook present (/config/scripts/post-config.d/localdns.sh)"
  else bad "boot hook missing: the stack would not come back after a reboot"; fi
  if [ -n "$BIN_NAME" ] && [ -f "$KIT/localdns/dist/$BIN_NAME.sha256" ]; then
    want=$(cut -d' ' -f1 "$KIT/localdns/dist/$BIN_NAME.sha256")
    have=$(sha256sum "$HOME_DIR/bin/dnsmasq-blocker" 2>/dev/null | cut -d' ' -f1)
    if [ "$have" = "$want" ]; then pass "installed blocker is the release binary $BIN_NAME (sha256 ${want:0:16}...)"
    else bad "installed blocker has sha256 ${have:-none}, the release binary $want"; fi
  else info "no kit at $KIT: the installed binary is not compared with the release"; fi
  "$HOME_DIR/bin/dnsmasq-blocker" --version 2>/dev/null | sed -n '1,2p' | indent
  # Unbound: install.sh records the tarball's checksum in unbound/<name>/.sha256 (kits since the static build)
  ub_sum=$(ls -1 "$KIT"/localdns/dist/unbound-*-mips-static.tar.gz.sha256 2>/dev/null | head -1)
  if [ -n "$ub_sum" ]; then
    ub_name=$(basename "$ub_sum" .tar.gz.sha256); want=$(cut -d' ' -f1 "$ub_sum")
    have=$(cat "$HOME_DIR/unbound/$ub_name/.sha256" 2>/dev/null)
    if [ "$have" = "$want" ] && [ "$(readlink "$HOME_DIR/unbound/current")" = "$ub_name" ]; then
      pass "installed Unbound is the release tarball $ub_name.tar.gz (sha256 ${want:0:16}...)"
    else bad "installed Unbound: unbound/current is '$(readlink "$HOME_DIR/unbound/current")', recorded sha256 '${have:-none}', the release's $want"; fi
    "$HOME_DIR/unbound/current/bin/unbound" -V 2>/dev/null | sed -n '1p;/^Linked libs/p' | indent
  else info "the kit has no static Unbound (a v0.1.x kit: Debian stretch's 1.6.0)"; fi

  # ------------------------------------------------------------------ 5. self-test
  step "5. Self-test (loopback${FRONT:+, and read-only queries to $FRONT:53})"
  out=$("${CLEAN[@]}" "FRONT=$FRONT" "$HOME_DIR/bin/localdns-selftest.sh" 2>&1); rc=$?
  printf '%s\n' "$out" | indent
  if [ "$rc" = 0 ]; then pass "self-test: all checks passed"
  else bad "self-test: $rc check(s) failed (the FAIL lines above)"; fi

  # ------------------------------------------------------------------ 6. the LAN path
  step "6. The router's own resolver"
  lan_procs_after=$(procs '^dnsmasq$'); lan_hash_after=$(lan_conf_hash)
  if [ "$lan_procs_after" = "$lan_procs_before" ] && [ "$lan_hash_after" = "$lan_hash_before" ]; then
    pass "EdgeOS dnsmasq: same process and same configuration as at the start (sha256 ${lan_hash_after:0:16}...)"
  else
    warn "EdgeOS dnsmasq changed during the run; this script does not touch it, an EdgeOS event (a DHCP renewal on the WAN, for example) can restart it"
    echo "      before ($lan_hash_before):"; printf '%s\n' "$lan_procs_before" | indent
    echo "      after ($lan_hash_after):"; printf '%s\n' "$lan_procs_after" | indent
  fi
  if wired; then info "the router's dnsmasq forwards to the stack (phase B is done)"
  else info "not wired: the LAN does not use the stack yet (expected before phase B)"; fi

  # ------------------------------------------------------------------ 7. CPU per query
  if [ "$DO_BENCH" = 1 ]; then
    step "7. CPU per query on this router (bench/dm-knee-test.sh: loopback port 5399, nice 19)"
    if [ ! -f "$KIT/bench/dm-knee-test.sh" ]; then warn "no kit at $KIT: benchmark skipped"
    elif [ ! -s "$LIST" ]; then bad "no blocklist: benchmark skipped"
    elif port_used 5399; then bad "port 5399 is in use: benchmark skipped"
    else
      mkdir -p "$BENCH"
      sed -n 's|^local=/\(.*\)/$|\1|p' "$LIST" > "$BENCH/domains.txt"
      n=$(wc -l < "$BENCH/domains.txt"); info "list: $n names"
      bins="release:$HOME_DIR/bin/dnsmasq-blocker"
      if [ "$DO_STOCK" = 1 ] && [ -x "$STOCK" ]; then bins="$bins stock:$STOCK"; fi
      for lb in $bins; do
        label=${lb%%:*}; bin=${lb#*:}
        info "$label: $bin"
        "${CLEAN[@]}" "DRILL=$HOME_DIR/bin/drill" bash "$KIT/bench/dm-knee-test.sh" "$BENCH/domains.txt" "$bin" > "$BENCH/$label.txt" 2>&1
        indent < "$BENCH/$label.txt"
      done
      kill_bench
      # shellcheck disable=SC2046
      set -- $(rows "$BENCH/release.txt" | head -1 | awk '{print $1, $4}') $(rows "$BENCH/release.txt" | tail -1 | awk '{print $1, $4}')
      if [ $# -ne 4 ]; then bad "the benchmark of the release binary produced no table"
      elif [ "$3" != "$n" ]; then bad "the benchmark stopped before the full list (last size $3 of $n)"
      elif [ "$4" -le "$CPU_LIMIT_US" ]; then pass "release binary: $4 us of CPU per unlisted query at $3 entries ($2 us at $1; expected about 200)"
      else bad "release binary: $4 us per query at $3 entries (limit $CPU_LIMIT_US): keep the stack unwired"; fi
      if [ -s "$BENCH/stock.txt" ]; then
        s=$(rows "$BENCH/stock.txt" | tail -1 | awk '{print $4}')
        if [ -n "$s" ] && [ $# -eq 4 ] && [ "$4" -gt 0 ]; then
          info "EdgeOS dnsmasq on the same list: $s us per query, $(awk -v a="$s" -v b="$4" 'BEGIN {printf "%.1f", a / b}') times the release binary's"
        else info "EdgeOS 2.85: no complete table (see above)"; fi
      fi
    fi
  fi

  # ------------------------------------------------------------------ 8. memory
  step "8. Memory"
  for u in localdns-unbound localdns-blocker; do
    pid=$(unit_pid "$u"); [ -n "$pid" ] && [ "$pid" != 0 ] && info "$u: $(mem_of "$pid")"
  done
  free -m | indent
  COMPLETE=1
  summary
  [ "$nfail" = 0 ]
}

REPORT=$BASE/acceptance-$(date +%Y%m%d-%H%M%S).txt
mkdir -p "$BASE" 2>/dev/null || { echo "cannot create $BASE" >&2; exit 1; }
main 2>&1 | tee "$REPORT"
exit "${PIPESTATUS[0]}"
