#!/bin/bash
# shellcheck disable=SC2034  # out and rc are read inside the eval of check()
# test-sanitize.sh - checks sanitize.sh on fixtures with fake credentials. Exit status: failures.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); SAN=$HERE/sanitize.sh; fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails+1)); fi; }
boot=$(cat <<'B'
system {
    login {
        user admin {
            authentication {
                encrypted-password $5$FAKEsalt$FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE
                plaintext-password ""
                public-keys me@laptop {
                    key AAAAC3NzaC1lZDI1NTE5AAAAIFAKEFAKEFAKE
                    type ssh-ed25519
                }
            }
            level admin
        }
    }
}
service {
    snmp {
        community public {
            authorization ro
        }
    }
}
interfaces {
    ethernet eth0 {
        description "LAN: keep me"
        address 192.168.1.1/24
    }
}
B
)
out=$(printf '%s\n' "$boot" | "$SAN"); rc=$?
check "boot: exit 0" '[ "$rc" = 0 ]'
check "boot: hash removed" '! grep -q "\$5\$" <<<"$out"'
check "boot: plaintext-password removed" '! grep -q plaintext-password <<<"$out"'
check "boot: snmp community removed" '! grep -q "community public" <<<"$out"'
check "boot: public key kept" 'grep -q "type ssh-ed25519" <<<"$out"'
check "boot: braces still balanced" '[ "$(grep -c "{" <<<"$out")" = "$(grep -c "}" <<<"$out")" ]'
check "boot: dropped block has no orphan child" '! grep -q "authorization ro" <<<"$out"'
check "boot: other lines kept" 'grep -q "LAN: keep me" <<<"$out" && grep -q "address 192.168.1.1/24" <<<"$out"'
cmds=$(cat <<'C'
set interfaces ethernet eth0 address 192.168.1.1/24
set system login user admin authentication encrypted-password '$6$FAKE$FAKE'
set system login user admin level admin
set interfaces wireguard wg0 private-key /config/auth/wg.key
set vpn ipsec site-to-site peer 192.0.2.1 authentication pre-shared-secret 'hunter2'
C
)
out=$(printf '%s\n' "$cmds" | "$SAN"); rc=$?
check "commands: exit 0" '[ "$rc" = 0 ]'
check "commands: hash, private key, psk removed" '! grep -qE "\\\$6\\\$|private-key|hunter2" <<<"$out"'
check "commands: other lines kept" '[ "$(wc -l <<<"$out")" = 2 ]'
out=$(printf 'set foo bar "$1$abc$defghijk"\n' | "$SAN" 2>/dev/null); rc=$?
check "leftover hash in an unknown node: exit 2, no output" '[ "$rc" = 2 ] && [ -z "$out" ]'
out=$(printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n' | "$SAN" 2>/dev/null); rc=$?
check "PEM private key: exit 2" '[ "$rc" = 2 ]'
[ "$fails" = 0 ] && echo "ALL PASSED"; exit "$fails"
