# kampala: site notes

What the configuration files do not say. Facts are dated; "measured" means seen on this network,
"inferred" means reasoned from evidence and not checked directly.

## Hardware and firmware

- Ubiquiti EdgeRouter 6P, Cavium Octeon III, 4 cores at 1 GHz, 1 GB RAM (about 840 MB available), 4 GB eMMC.
  Bought second-hand; deployed 2026-11-25, replacing an EdgeRouter X SFP whose admin password had been
  lost. The ER-X is a cold spare (its reset button clears the password).
- EdgeOS v3.0.1 (build 5862409): Debian 9.13 userland, glibc 2.24, systemd 232, BusyBox 1.27.2;
  64-bit kernel, **32-bit big-endian (o32) MIPS userland**; `/etc/nsswitch.conf` says `compat`.
- **The clock starts at 2015-01-01 at boot** (inferred: the login banner showed "Last login: Thu Jan 1
  00:18:33 2015" after the factory reset; the ER-X behaved the same). The router depends on NTP for the
  time. This matters to DNSSEC validation: see [docs/guide/operations.md](../docs/guide/operations.md),
  "Clock at boot". Check with `date` right after the next reboot.

## Ports

| Port | Role | Notes |
|---|---|---|
| `eth0` | LAN, `192.168.1.1/24` and `2a02:8424:724a:eb02::1/64` | MAC `68:d7:9a:3b:be:b0`; router advertisements for the DMZ /64; LLDP |
| `eth1` | WAN via the ISP box (NB6VAC) | DHCPv4 from the box (`192.168.0.77` in December 2026), SLAAC in the box's own /64; MAC `68:d7:9a:3b:be:b1`, link-local `fe80::6ad7:9aff:fe3b:beb1` |
| `eth2` | WAN direct to the ONT, **dormant** (not cabled) | the box's identity: vendor class, client id, cloned MAC `e4:5d:51:c6:32:08`, DHCPv6-PD /56; see "Direct-to-ONT" below |
| `eth3`-`eth5` | unused | `eth5` is the SFP port |

## Upstream

- ISP: SFR, FTTH, 1 Gbit/s symmetric, separate ONT with an RJ-45 port, ISP box NB6VAC
  (`NB6VAC-MAIN-R4.0.47h5`, access profile "FTTH", connectivity "IPv6 & IPv4 CGNAT").
- **IPv4 is behind carrier-grade NAT**: no inbound IPv4 is possible, whatever this router does.
- The box's LAN was moved to `192.168.0.0/24` so that the router could keep `192.168.1.0/24`.
- The box keeps its standard configuration so that the household can call the ISP's support when the
  owner is away (the reason the router sits behind the box and not in its place).
- **IPv6**: the box receives a /56 by DHCPv6 (`2a02:8424:724a:eb00::/56` since November 2026; it was
  `2a02:8428:affc:300::/56` before, so the prefix **does change**, at least when the box reconnects). It
  uses `eb01::/64` on its own LAN and does **not** delegate a prefix to a downstream router. Its "DMZ pour
  l'IPv6" page routes a second /64 (`eb02::/64`) to a next hop typed in the "Adresse IP" field.
  - The field must hold the router's `eth1` **link-local** address (`fe80::6ad7:9aff:fe3b:beb1`). With the
    previous router's link-local left in it, the box kept soliciting the dead address and IPv6 replies were
    lost; with a global address in it, nothing changed (measured, 2026-11-25).
  - The setting survives a reboot of the box (measured, 2026-12).
  - The box answers for `eb02::1` itself (inferred from hop limits: replies from `eb02::1` arrive with
    one hop less than from an address on the router). Harmless: LAN clients reach the router on-link.
  - The box does not filter the DMZ /64 (per a lafibre.info thread and the ISP's own warning); this
    router's `WANv6_IN` is the only inbound filter for LAN hosts.

## Renumbering procedure (when the ISP changes the /56)

1. Read the new DMZ /64 on the box's IPv6 page.
2. On the router: replace the `eth0` address and the router-advertisement prefix with the new /64, and keep
   the old prefix advertised for a while with `preferred-lifetime 0` and `valid-lifetime 7200`, so clients
   deprecate it at once.
3. **Delete** the old prefix stanza after a few minutes: as long as it is advertised, each advertisement
   re-arms the 2-hour valid lifetime and the old addresses never expire (RFC 4862, section 5.5.3 e).
4. Update anything else that names the prefix (firewall rules, DNS records, the box's DMZ page if its
   gateway field ever took a global address).

## LAN

- `192.168.1.0/24`; DHCP from `.50` to `.199` by the router (ISC dhcpd, not dnsmasq), DNS server
  handed out: `192.168.1.1`; servers have static addresses below `.50`.
- `192.168.1.3` hosts the Pi-hole (a container) and the UniFi controller (the DHCP option points the
  access points at it).
- Hosts use jumbo frames (MTU 9000) among themselves on the switches; the router's `eth0` is 1500, so routed
  traffic is 1500. The router advertises MTU 1500 in its router advertisements.

## DNS, as of 2026-12-15

- Why local recursion: autonomy from public resolvers, which legal action over copyright is squeezing out
  ([decision 0001](../docs/decisions/0001-resolve-on-the-router.md), [concepts](../docs/guide/concepts.md)),
  and because resolving from the root is how the Internet was meant to work. Forwarding everything to DNS4EU
  would be good enough for the priorities below; it would not be independent (owner, 2026-12-13).
- The owner's priorities, in order: availability, malware blocking, ad blocking. Privacy is a "nice to
  have" that must not get in the way of the rest: names that fail locally and go to DNS4EU or Cloudflare are
  an accepted cost, and so is DNS being down for a while after a reboot (owner, 2026-12-13).
- Front end: the router's dnsmasq (EdgeOS; it reports 2.85, its package is `2.90-2+t5862402.er.3.0.1`):
  `cache-size 10000`, `listen-on eth0`, `strict-order`.
- Since 2026-12-12 14:49 (step B2 of the [runbook](../docs/guide/deployment.md)), and saved: the front
  end's servers are `127.0.0.1#5301` (the `localdns` blocker), then `127.0.0.1#5335` (its Unbound), with
  `no-resolv`. The blocker asks Unbound first, then DNS4EU "protective + ad blocking" over IPv6
  (`2a13:1001::86:54:11:13`) and IPv4 (`86.54.11.13`), then Cloudflare over IPv6 (`2606:4700:4700::1111`).
  The Pi-hole receives no queries. (Corrected 2026-12-15: this said "committed, not saved"; on 2026-12-15
  at 22:47 `/config/config.boot` already held these options, so a reboot keeps them.)
- Before B2, and in [config/](config/) until the next `pull-config.sh`: servers in order `192.168.1.3`
  (Pi-hole, which forwards to DNS4EU "protective + ad blocking" `86.54.11.13` and `86.54.11.213`), then
  `1.1.1.1`, then `86.54.11.100` (DNS4EU unfiltered).
- History: Quad9 was the fallback until 2026-11-24, when Quad9 stopped answering French addresses rather
  than apply a court-ordered block. UncensoredDNS (`91.239.100.100`) then stopped answering from here, and
  FDN was unreachable (2026-12-03); hence Cloudflare and DNS4EU.
- Measured behaviour of the EdgeOS dnsmasq under `strict-order`: it moves to the next server only when the
  client retries (a single-try client fails while the first server is down), and immediately on a
  SERVFAIL only for clients that send no EDNS; after the last server fails, the client gets no reply.
  Consequence observed: DNSSEC-bogus test names leak to `1.1.1.1` (seen on dnscheck.tools, with the
  configuration before B2).
- Soak: 2026-12-12 to 2026-12-15, passed (nothing noticed, no restart, the Pi-hole unused; figures in
  [journal 06](../docs/journal/06-phase-b-and-a-current-unbound.md)). Left of phase C: a reboot test and
  the decision on the fallbacks.

## Firewall and offload

- `WAN_LOCAL` and `WANv6_LOCAL` (to the router): stateful, default drop; ICMPv6 accepted. Tested from the
  Internet on 2026-11-25: ports 22, 53, 80, 443 filtered.
- `WANv6_IN` (forwarded to the LAN), on `eth1` in: stateful, default drop, ICMPv6 accepted. No host is
  exposed today.
- **Gaps**: no IPv4 `WAN_IN`; `eth2` has neither `WAN_IN` nor `WANv6_IN`; `WANv6_LOCAL` does not accept
  DHCPv6 replies (needed by `eth2`'s prefix delegation). Fixes in [proposed-changes.md](proposed-changes.md).
- Offload: `system offload ipv4 forwarding` and `ipv6 forwarding`. On Octeon, NAT offload is part of
  forwarding offload; `hwnat` is the ER-X's (MediaTek) mechanism and is rejected here.
- MTU: `eth1` is 1500. It was 1480, inherited from the ER-X; with the MSS clamp at 1452 (1492-byte
  packets) forwarded TCP broke on full-size segments while ping and the router's own traffic worked.
  The clamp at 1452 is now merely conservative (1460 would be exact).

## Direct-to-ONT (not done; analysis 2026-12)

The aim: cable the ONT to `eth2` and leave the box out, so that the router receives the /56 itself by
DHCPv6-PD and no manual DMZ step survives a renumbering. Prerequisites, all unchecked:

- the box's exact DHCPv4 vendor class (the staged one names firmware `h3`; the box runs `h5`) and whether
  DHCPv6 needs a vendor option 16 (a capture of the box's own exchange settles both);
- the firewall gaps above closed for `eth2` first;
- the LAN /64: with PD, `eth0` gets a delegated /64 (`prefix-id`), and the static `eb02` address no longer
  matches;
- a fallback that "local hands" can perform: moving one cable back to the box must restore service without
  a configuration change (two default routes with distances 1 and 10 do not achieve that by themselves while
  `eth1` keeps its link).

## History

- 2026-01: ER-X SFP inserted behind the box. Videos and speed tests that used to stall at start no longer
  did; throughput unchanged; the root cause (the box's UDP handling was the leading hypothesis) was never
  proven. Hardware NAT had to be enabled for the ER-X to route at line rate (340 Mbit/s without, 935 with).
- 2026-01/02: IPv6 via the box's DMZ; ad blocking first on the ER-X's dnsmasq, later on the Pi-hole (the ER-X
  ran out of memory with Traffic Analysis enabled, and was crushed by Pi-hole-sized lists).
- 2026-11-24: Quad9 leaves France; the ER-X is locked (lost password); the ER-6P replaces it the next day
  (factory reset, firmware 1.x to 3.0.1, configuration loaded from the ER-X backup, then fixed: Octeon
  offload, `eth1` MTU, unused ports, the ISP's new /56, the DMZ gateway, `WANv6_IN`).
- 2026-12-03: public fallbacks changed to `1.1.1.1` and DNS4EU after UncensoredDNS and FDN failed from here.
- 2026-12-12: the front end forwards to the router-local `localdns` stack instead of the Pi-hole; a
  three-day soak follows, without incident.
- Narrative, with the mistakes made along the way: [docs/journal/](../docs/journal/).
