# 02. The ER-6P replaces a locked ER-X (2026-11-24 to 2026-12-03)

**Trigger.** On 2026-11-24 Quad9 stopped answering French addresses rather than apply a court-ordered block.
It was the router's DNS fallback; resolution became intermittent. The ER-X could not be reconfigured (lost
password). An EdgeRouter 6P (60 €, second-hand) had been waiting for a weekend.

**Migration.** Factory reset, firmware 1.x to v3.0.1, then the ER-X's configuration loaded on the CLI (the GUI
restore wants a full `.tar.gz`). The first `commit` failed on three counts, each instructive:

- unused ports `eth3`-`eth5` "cannot be deleted": `load` treats a port missing from the file as a deletion;
- "attempting to delete current user: ubnt": the file defined only `admin`;
- "hardware NAT offload is integrated into forwarding offload": `hwnat` is the ER-X's MediaTek mechanism;
  Octeon uses `system offload ipv4 forwarding` and `ipv6 forwarding`. The assistant had asserted that `hwnat`
  carried over. It did not.

Vyatta-style commits are not transactional: the failed commit had applied most of the file, which is why the
network worked while `compare` showed only two differences. `commit` is not `save`: two settings believed done (`strict-order`, the
deletion of the default user) turned out to be missing from the saved file.

**MTU.** The ER-X's `eth1 mtu 1480` came along. With the MSS clamp at 1452 (1492-byte packets), forwarded TCP
broke on full-size segments while ping and the router's own traffic worked: the box's web page timed out
from the LAN but loaded from the router. `mtu 1500` fixed it. The 1480 had come from an assumption (PPPoE
overhead) that did not apply to an Ethernet link to the box.

**IPv6, renumbered.** The ISP had given the box a different /56 (the box had reconnected). Clients were
moved to the new DMZ /64 by router advertisements deprecating the old prefix (`preferred-lifetime 0`). Two
details that took time: the box's DMZ "IP address" field still held the old router's link-local address, so
the box kept looking for a dead neighbour (a packet capture showed its solicitations); and a deprecated prefix
that stays in the advertisements never expires, because each advertisement re-arms the two-hour floor
(RFC 4862, 5.5.3 e). Detours that should not have been taken: the assistant proposed adding the old router's
link-local address to the new one, and proxy NDP, before reading the capture to the end. The owner's own
experiment (a global address in the field) showed the field takes a link-local next hop. The owner refused,
rightly, a design that would fail silently when the ISP renumbers while nobody is home: the direct-to-ONT
alternative (prefix delegation) was studied and deferred.

**DNS fallbacks that do not fall back.** The router's dnsmasq listed the Pi-hole first and public resolvers
after it. The assistant claimed that the order was a priority (it is not, without `strict-order`), then that
`strict-order` would fall back (it does, but only when the client retries: a client that tries once fails).
Measurements: with the Pi-hole stopped, single-try queries failed, two-try queries succeeded after 3 s.
UncensoredDNS stopped answering from this network, FDN was unreachable; Cloudflare and DNS4EU replaced them.
Then dnscheck.tools showed Cloudflare among the resolvers: a capture explained it. dnsmasq 2.85 retries the
next server at once on a SERVFAIL, but only for clients that send no EDNS, so DNSSEC test names, bogus by
design, leaked to the fallback. A workstation's Tailscale "MagicDNS" had meanwhile been answering its DNS and
spoiled several tests until noticed.

**Outcome.** The ER-6P has been in production since 2026-11-25; the configuration and the open issues are in
[République-ER6P-configuration/](../../République-ER6P-configuration/).
