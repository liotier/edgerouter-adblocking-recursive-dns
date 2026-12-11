#!/bin/bash
# blocker-update.sh - build the dnsmasq blocklist of the router-local blocker from external lists.
# Fail-safe by construction: any failure leaves the previous blocklist untouched, a failed
# download keeps the cached copy of that source, and the new list is only installed after
# sanity checks and `dnsmasq --test`.
#   build  (default): fetch, parse, check, install the list file. No restart.
#   apply           : build, then restart the blocker and verify it; roll back on failure.
#   --force         : rebuild even when no input changed since the last successful run.
# Exit codes: 0 ok (changed or unchanged), 1 refused by a sanity check, 2 configuration error,
#             3 apply failed and the previous list was restored, 4 another run is in progress.
#
# Files (LOCALDNS_HOME defaults to /config/user-data/localdns):
#   $ETC/sources.conf   the list of blocklist URLs (YOUR file: the installer never overwrites it)
#   $ETC/allow.txt      domains that must always resolve (override a blocked parent), one per line
#   $ETC/extra-block.txt  extra domains to block, one per line
#   $ETC/localdns.conf  optional settings, plain VAR=value lines (see localdns.conf.example)
#   $VAR/               state: cache/ (last good copy of every source), blocklist.conf, last-run.log
set -u
export LC_ALL=C
HOME_DIR=${LOCALDNS_HOME:-/config/user-data/localdns}
ETC=${BLOCKER_ETC:-$HOME_DIR/etc}
VAR=${BLOCKER_VAR:-$HOME_DIR/var}
# settings file: sourced first, so a value set there wins over the environment
[ -r "$ETC/localdns.conf" ] && . "$ETC/localdns.conf"
SRC=$ETC/sources.conf; ALLOW=$ETC/allow.txt; EXTRA=$ETC/extra-block.txt
CACHE=$VAR/cache; OUT=$VAR/blocklist.conf; LOG=$VAR/last-run.log; STAMP=$VAR/inputs.sha256
UPSTREAM=${UPSTREAM:-127.0.0.1#5335}
MIN_TOTAL=${MIN_TOTAL:-300000}; MAX_TOTAL=${MAX_TOTAL:-3000000}
MAX_SHRINK_PCT=${MAX_SHRINK_PCT:-30}; MAX_GROW_PCT=${MAX_GROW_PCT:-50}
CURL=${CURL:-curl}; DNSMASQ=${DNSMASQ:-$HOME_DIR/bin/dnsmasq-blocker}
RESTART_CMD=${RESTART_CMD:-systemctl restart localdns-blocker}
if [ -z "${DRILL:-}" ]; then
  if [ -x "$HOME_DIR/bin/drill" ]; then DRILL=$HOME_DIR/bin/drill; else DRILL=drill; fi
fi
PROBE_PORT=${PROBE_PORT:-5301}
MODE=build; FORCE=${FORCE:-0}
for a in "$@"; do
  case "$a" in build|apply) MODE=$a ;; --force) FORCE=1 ;; *) echo "usage: $0 [build|apply] [--force]" >&2; exit 2 ;; esac
done

mkdir -p "$ETC" "$VAR" "$CACHE" || exit 2
exec 9>"$VAR/.lock"; flock -n 9 || { echo "another blocker-update run is in progress"; exit 4; }
: > "$LOG"
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
[ -r "$SRC" ] || { log "ERROR: $SRC missing"; exit 2; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blocker-work.XXXXXX") || exit 2   # RAM-backed on EdgeOS: no eMMC wear
trap 'rm -rf "$WORK"; rm -f "$OUT.new"' EXIT

# parse FORMAT FILE -> one lowercase domain per line on stdout; counts on stderr
parse() {
  awk -v fmt="$1" '
    function valid(d,   n, p, i) {
      if (length(d) > 253 || length(d) < 4) return 0
      if (d !~ /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/) return 0
      if (d !~ /\.[a-z][a-z0-9-]*$/) return 0
      n = split(d, p, ".")
      for (i = 1; i <= n; i++) if (length(p[i]) > 63) return 0
      return 1
    }
    BEGIN { skip["localhost.localdomain"]; skip["ip6-localhost"]; skip["ip6-loopback"] }
    { sub(/\r$/, ""); line = $0 }
    line ~ /^[ \t]*$/ || line ~ /^[ \t]*[#!]/ || line ~ /^\[/ { next }
    {
      d = ""
      if (fmt == "hosts") {
        sub(/[ \t]*#.*/, "", line); $0 = line
        if (NF >= 2 && $1 ~ /^[0-9a-fA-F:.]+$/) d = tolower($2)
      } else if (fmt == "abp") {
        if (line ~ /^\|\|[^\/*^|$@ ]+\^$/) d = tolower(substr(line, 3, length(line) - 3))
      } else {
        sub(/[ \t]*#.*/, "", line); $0 = line
        if (NF == 1) d = tolower($1)
      }
      if (d != "" && !(d in skip) && valid(d)) { print d; ok++ } else bad++
    }
    END { printf "parsed=%d rejected=%d\n", ok, bad > "/dev/stderr" }
  ' "$2"
}

# ---------------------------------------------------------------- 1. fetch (keep cache on failure)
declare -A got
while read -r name fmt min url rest; do
  case "$name" in ''|'#'*) continue ;; esac
  [ -n "$url" ] || { log "ERROR: bad line in sources.conf: $name"; exit 2; }
  case "$fmt" in hosts|abp|plain) ;; *) log "ERROR: unknown format '$fmt' for $name"; exit 2 ;; esac
  [ "${got[$name]:-}" = 1 ] && continue                   # an earlier mirror already worked
  dl=$WORK/$name.dl
  if $CURL -fsSL --max-time 300 --retry 1 -o "$dl" "$url" 2>>"$LOG" \
     && [ -s "$dl" ] && ! head -c 1024 "$dl" | grep -qi '<html'; then
    stats=$(parse "$fmt" "$dl" 2>&1 >"$WORK/$name.dom"); n=$(wc -l < "$WORK/$name.dom")
    if [ "$n" -ge "$min" ]; then
      if cmp -s "$dl" "$CACHE/$name.txt" 2>/dev/null; then log "source $name: unchanged ($n entries) <- $url"
      else mv "$dl" "$CACHE/$name.txt"; log "source $name: updated ($n entries, $stats) <- $url"; fi
      got[$name]=1
    else log "source $name: REJECTED download from $url ($n entries < minimum $min; $stats)"; fi
  else log "source $name: fetch failed from $url"; fi
done < "$SRC"

# ---------------------------------------------------------------- 2. collect (stale cache is fine)
: > "$WORK/all.dom"; used=0
while read -r name fmt min url rest; do
  case "$name" in ''|'#'*) continue ;; esac
  [ -f "$WORK/seen.$name" ] && continue; : > "$WORK/seen.$name"
  if [ -f "$CACHE/$name.txt" ]; then
    [ "${got[$name]:-}" = 1 ] || log "source $name: STALE, using cached copy from $(date -r "$CACHE/$name.txt" '+%F %T')"
    parse "$fmt" "$CACHE/$name.txt" 2>/dev/null >> "$WORK/all.dom"; used=$((used+1))
  else log "source $name: MISSING (no download, no cache)"; fi
done < "$SRC"
[ "$used" -gt 0 ] || { log "REFUSED: no source available"; exit 1; }
# caches of sources removed from sources.conf: listed now, deleted only after a successful run
: > "$WORK/prune.list"
for f in "$CACHE"/*.txt; do
  [ -e "$f" ] || continue; n=$(basename "$f" .txt)
  [ -f "$WORK/seen.$n" ] || echo "$f" >> "$WORK/prune.list"
done
prune_cache() {
  local f
  while read -r f; do [ -n "$f" ] && rm -f "$f" && log "source $(basename "$f" .txt): no longer in sources.conf, cache removed"; done < "$WORK/prune.list"
}
[ -f "$EXTRA" ] && parse plain "$EXTRA" 2>/dev/null >> "$WORK/all.dom"

# allow list: user entries plus the hosts of the list URLs (so that updating can never be blocked)
{ [ -f "$ALLOW" ] && parse plain "$ALLOW" 2>/dev/null
  awk '$1!="" && $1!~/^#/ {u=$4; sub(/^[a-z]+:\/\//,"",u); sub(/[\/:].*/,"",u); if (u ~ /\./) print u}' "$SRC"
} | sort -u > "$WORK/allow.dom"

# ---------------------------------------------------------------- 2b. nothing to do? (apply mode only)
# A manual `build` never skips: it is the way to look at a list without touching the running blocker.
NEWSTAMP=$( { cat "$SRC" "$ALLOW" "$EXTRA" 2>/dev/null; echo "upstream=$UPSTREAM"; cat "$CACHE"/*.txt 2>/dev/null; } | sha256sum | cut -d' ' -f1 )
if [ "$MODE" = apply ] && [ "$FORCE" != 1 ] && [ -f "$OUT" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$NEWSTAMP" ]; then
  log "no input changed since the last successful apply; nothing to do"; exit 0
fi

# ---------------------------------------------------------------- 3. build the dnsmasq file
# keys = labels reversed + trailing dot; after sorting, every child follows its parent directly,
# so one pass drops names covered by a listed parent (local=/parent/ already blocks them).
awk '{ n = split($0, p, "."); s = ""; for (i = n; i >= 1; i--) s = s p[i] "."; print s }' "$WORK/all.dom" \
  | sort -u -S 64M -T "$WORK" > "$WORK/all.keys"
awk '{ n = split($0, p, "."); s = ""; for (i = n; i >= 1; i--) s = s p[i] "."; print s }' "$WORK/allow.dom" > "$WORK/allow.keys"
{
  echo "# generated $(date '+%F %T') by blocker-update.sh - do not edit"
  awk -v af="$WORK/allow.keys" '
    BEGIN { while ((getline a < af) > 0) allow[a] = 1 }
    {
      if ($0 in allow) next
      if (last != "" && index($0, last) == 1) { covered++; next }
      last = $0
      k = $0; sub(/\.$/, "", k); n = split(k, p, "."); s = ""
      for (i = n; i >= 1; i--) s = s (s == "" ? "" : ".") p[i]
      printf "local=/%s/\n", s
    }
    END { printf "# covered-by-parent=%d\n", covered }
  ' "$WORK/all.keys"
  while read -r d; do echo "server=/$d/$UPSTREAM"; done < "$WORK/allow.dom"
} > "$OUT.new"
count=$(grep -c '^local=/' "$OUT.new")
log "built $count entries ($(grep '^# covered' "$OUT.new"), $(wc -l < "$WORK/allow.dom") allow overrides, $(wc -l < "$WORK/all.dom") parsed names from $used sources)"

# ---------------------------------------------------------------- 4. sanity checks
if [ "$count" -lt "$MIN_TOTAL" ] || [ "$count" -gt "$MAX_TOTAL" ]; then
  log "REFUSED: $count entries outside [$MIN_TOTAL, $MAX_TOTAL]; previous list kept"; exit 1; fi
if [ -f "$OUT" ]; then
  old=$(grep -c '^local=/' "$OUT")
  if [ "$old" -gt 0 ]; then
    if [ $(( count * 100 )) -lt $(( old * (100 - MAX_SHRINK_PCT) )) ]; then
      log "REFUSED: list shrinks from $old to $count (more than $MAX_SHRINK_PCT %); previous list kept"; exit 1; fi
    if [ $(( count * 100 )) -gt $(( old * (100 + MAX_GROW_PCT) )) ]; then
      log "REFUSED: list grows from $old to $count (more than $MAX_GROW_PCT %); previous list kept"; exit 1; fi
  fi
  if cmp -s "$OUT" "$OUT.new" || diff <(grep -v '^# generated' "$OUT") <(grep -v '^# generated' "$OUT.new") >/dev/null; then
    log "blocklist unchanged ($count entries)"; prune_cache; [ "$MODE" = apply ] || exit 0; rm -f "$OUT.new"; unchanged=1; echo "$NEWSTAMP" > "$STAMP"
  fi
fi
if [ -f "$OUT.new" ]; then
  if ! $DNSMASQ --test --conf-file="$OUT.new" >>"$LOG" 2>&1; then
    log "REFUSED: dnsmasq --test rejected the new list; previous list kept"; exit 1; fi
  [ -f "$OUT" ] && mv -f "$OUT" "$OUT.prev"
  mv -f "$OUT.new" "$OUT"; log "installed $OUT ($count entries)"; prune_cache
fi
[ "$MODE" = apply ] || exit 0
[ "${unchanged:-0}" = 1 ] && exit 0

# ---------------------------------------------------------------- 5. apply: restart and verify
probe() {
  local name r
  name=$(grep -m1 '^local=/' "$OUT" | sed 's|^local=/||; s|/$||')
  for _ in $(seq 1 "${PROBE_TRIES:-60}"); do
    r=$($DRILL -p "$PROBE_PORT" @127.0.0.1 "$name" A 2>/dev/null | grep -oE 'rcode: [A-Z]+')
    [ "$r" = "rcode: NXDOMAIN" ] && return 0
    sleep 2
  done
  return 1
}
if $RESTART_CMD >>"$LOG" 2>&1 && probe; then log "applied: blocker restarted and answering"; echo "$NEWSTAMP" > "$STAMP"; exit 0; fi
log "APPLY FAILED: restoring previous list"
if [ -f "$OUT.prev" ]; then mv -f "$OUT.prev" "$OUT"; $RESTART_CMD >>"$LOG" 2>&1; fi
exit 3
