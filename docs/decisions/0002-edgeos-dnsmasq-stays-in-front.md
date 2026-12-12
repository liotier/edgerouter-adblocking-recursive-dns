# 0002. The EdgeOS dnsmasq stays the front end

**Context.** EdgeOS runs dnsmasq as the LAN's DNS forwarder (configured by `service dns forwarding`); the
DHCP server is separate (ISC dhcpd). Replacing that dnsmasq means fighting the configuration system and the
firmware upgrades.

**Decision.** Leave it in place and in charge of the LAN-facing port, its cache and local names; plug the
stack in as its upstreams, in order, with `strict-order`: the blocker (`127.0.0.1#5301`), then Unbound
(`127.0.0.1#5335`), through two `options` lines.

**Consequences.** Reversible by deleting two lines. The front dnsmasq is EdgeOS's (it reports 2.85; its package is Debian's 2.90, rebuilt): it strips the AD bit
for clients, does not retry upstreams on its own (only when a client retries), and falls through on
SERVFAIL only for clients without EDNS. Public fallbacks, if any, live in the blocker's own file, where
their order is under our control, not in EdgeOS's generated file.

**Reopen if.** EdgeOS rejects or reorders the `options` lines (runbook step B0 checks), or a firmware update
changes the front dnsmasq's behaviour.
