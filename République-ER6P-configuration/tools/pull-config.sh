#!/bin/bash
# pull-config.sh - refresh config/ from the router, sanitized. Run on a workstation that can SSH to it.
#
#   République-ER6P-configuration/tools/pull-config.sh [user@router]     (default admin@192.168.1.1)
#
# The raw configuration is piped straight into sanitize.sh and never written to disk unsanitized.
# Afterwards: review `git diff`, then commit. Nothing is pushed.
# Untested against the router as written (the commands are the ones used by hand in December 2026).
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); CFG=$HERE/../config
ROUTER=${1:-admin@192.168.1.1}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

# 1. the saved configuration (what the router boots with), readable by the vyattacfg group
ssh "$ROUTER" cat /config/config.boot | "$HERE/sanitize.sh" > "$tmp/config.boot"
# 2. the running configuration as set commands (differs from 1. after a `commit` without `save`)
ssh "$ROUTER" /opt/vyatta/bin/vyatta-op-cmd-wrapper show configuration commands | "$HERE/sanitize.sh" > "$tmp/running.commands"
# 3. firmware identification, for the record
ssh "$ROUTER" /opt/vyatta/bin/vyatta-op-cmd-wrapper show version | grep -E '^(Version|Build ID|HW model)' > "$tmp/version.txt" || true

for f in config.boot running.commands; do [ -s "$tmp/$f" ] || { echo "empty $f: SSH or sanitize failed; nothing changed" >&2; exit 1; }; done
python3 -I "$HERE/boot2commands.py" "$tmp/config.boot" > "$tmp/config.commands"
if ! diff -q <(sort "$tmp/config.commands") <(sort "$tmp/running.commands") >/dev/null; then
  echo "NOTE: the running configuration differs from the saved one (a commit without save?):"
  diff <(sort "$tmp/config.commands") <(sort "$tmp/running.commands") | head -40 || true
fi
cp "$tmp/config.boot" "$tmp/config.commands" "$tmp/version.txt" "$CFG/"
git -C "$HERE/.." --no-pager diff --stat -- config/ || true
echo "Review with: git diff -- 'République-ER6P-configuration/config/'"
