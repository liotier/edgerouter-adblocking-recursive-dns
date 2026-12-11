#!/bin/bash
# sanitize.sh - remove credentials from an EdgeOS configuration before it goes anywhere public.
# Reads a config.boot (curly-brace format) or "show configuration commands" output on stdin (or a file),
# writes the sanitized text on stdout. Exit status 2, and NO output, if anything that looks like a secret
# survives the rules: the caller must then not commit.
#
#   tools/sanitize.sh < config.boot > config/config.boot
#
# Rules (both formats): every line whose node is one of the credential nodes below is deleted, whole.
# Deleting (not masking) is deliberate: a config.boot with a masked hash would load and lock you out;
# without the line, `commit` refuses an admin user that has no password, which fails safe.
set -euo pipefail
in=${1:-/dev/stdin}
NODES='encrypted-password|plaintext-password|pre-shared-secret|shared-secret|private-key|preshared-key|secret|password|md5-password|authentication-key|community|psk|passphrase|key-id-hash'
out=$(awk -v nodes="$NODES" '
  BEGIN { re = "^(" nodes ")$" }
  skip > 0 {                                               # inside a dropped config.boot block
    if ($0 ~ /\{[ \t]*$/) skip++
    if ($0 ~ /^[ \t]*\}[ \t]*$/) skip--
    next
  }
  {
    line = $0; n = split(line, t, /[ \t]+/); drop = 0
    if (t[1] == "") { first = t[2] } else { first = t[1] }
    if (first == "set" || first == "delete") {            # command format: any token may be the node
      for (i = 1; i <= n; i++) if (t[i] ~ re) { drop = 1; break }
    } else if (first ~ re) drop = 1                         # config.boot: the node is the first token
    if (drop && first != "set" && first != "delete" && line ~ /\{[ \t]*$/) skip = 1   # drop the whole block
    if (!drop) print line
  }' "$in")
# Last line of defence: crypt hashes, PEM private keys, WireGuard-style base64 keys after a key node.
if printf '%s\n' "$out" | grep -qE '\$(1|2[aby]|5|6|y)\$[^ ]|BEGIN [A-Z ]*PRIVATE KEY|private-key|pre-shared'; then
  echo "sanitize.sh: something that looks like a secret survived; refusing to output anything" >&2
  exit 2
fi
printf '%s\n' "$out"
