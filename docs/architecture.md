# Architecture

## Goal

LAN clients must keep resolving names when **nothing but the router** is working: no other host on the LAN
(a Pi-hole, a NAS), no public resolver, no blocklist server. Ad and tracker blocking is a feature on top of
that, not a dependency: a failed list update, a dead blocker or a missing list degrades blocking, never
resolution. Public resolvers are optional and off by default (censorship and withdrawal of public
resolvers from some countries was the original motivation, and so was not wanting a second box in the
critical path).

## The chain

```
LAN clients (DHCP hands out only the router as DNS)
      |  udp/tcp 53
      v
+--------------------------------------------------------------+
| EdgeOS dnsmasq (stock 2.85, unchanged)   192.168.1.1:53      |
|   DHCP, local names, cache (10,000 entries), strict-order    |
|   server=127.0.0.1#5301   (1st)                              |
|   server=127.0.0.1#5335   (2nd)                              |
+-------------------+-----------------------+------------------+
                    |                       |
        1st         v                       | 2nd (only when the 1st gives no usable answer)
+-----------------------------------+       |
| blocker: dnsmasq 2.91r3, static   |       |
|   127.0.0.1:5301, no cache,       |       |
|   --proxy-dnssec, strict-order    |       |
|   local=/blocked.example/ x 1.17M |       |
|   -> NXDOMAIN for listed names    |       |
|   server=127.0.0.1#5335  ---------+---+   |
|   #server=1.1.1.1  (optional)     |   |   |
+-----------------------------------+   |   |
                                        v   v
                         +-----------------------------+
                         | Unbound 1.6.0 (Debian 9)    |
                         |   127.0.0.1:5335            |
                         |   recursive, DNSSEC         |
                         |   validating, QNAME-min.    |
                         +--------------+--------------+
                                        | root servers, TLD and authoritative servers
                                        v
                                    the Internet
```

| Process | Binary | Listens | Memory (router) | Role |
|---|---|---|---|---|
| EdgeOS dnsmasq | stock | 192.168.1.1:53 | existing | DHCP, local names, the LAN-facing cache and the only thing clients talk to |
| blocker | `dnsmasq-blocker` (this repository's patched 2.91) | 127.0.0.1:5301 | about 60 MB | answers NXDOMAIN for listed names, forwards the rest |
| Unbound | Debian stretch 1.6.0 | 127.0.0.1:5335 | about 12 MB at rest | recursive resolution with DNSSEC validation |
| updater | `blocker-update.sh` | none | peak not measured | rebuilds the list daily, restarts the blocker |

## Why these pieces

**Keep the EdgeOS dnsmasq as the front.** It owns DHCP leases, `static-host-mapping` names and the
firewall's idea of DNS; replacing it means re-implementing the part of EdgeOS that is risky to touch. The
stack therefore plugs in as "an upstream" and can be removed by reverting two `options` lines.

**A separate blocker instead of a big list inside the front dnsmasq.** The front dnsmasq's 2.85 (a) has the
per-query scan problem ([findings.md](findings.md)) and cannot be patched in place, (b) would be restarted
by every EdgeOS `commit`, and (c) needs a restart to reload a list (`SIGHUP` does not re-read `local=` lines
of `conf-file`). A list refresh restarts only the blocker, and the front keeps serving from its own cache
and falls through to Unbound meanwhile.

**dnsmasq as the blocker, not Unbound's `local-zone`.** The blocker was meant to be the same program already
trusted on the router, with `local=/domain/` giving subtree blocking and exemptions
(`server=/name/ip#port`) for free, and a measured cost (about 50 bytes per entry). Blocking inside Unbound
with a million `local-zone` entries was **not evaluated** on the router; Unbound 1.6.0 is old and its
zone-tree memory per entry is not known here.

**Unbound for recursion.** Small, validating, available as a stretch package for the router's 32-bit big-endian
MIPS userland, and it ran at about 12 MB resident. It is an old release (1.6.0, with Debian's security patches up to the stretch archive's freeze),
accepted on a LAN-only router for this use; the root trust anchor is pinned and needs a manual step at a root key rollover
([operations.md](operations.md)).

**Order and failure.** The blocker is first so that every query is filtered; Unbound is second so that a
dead or restarting blocker degrades to "no blocking" instead of "no DNS". Under `strict-order`, dnsmasq
tries servers in the configured order and moves down when a server gives no answer; the observed behaviour
for SERVFAIL (immediate retry on the next server, only for clients without EDNS) is in
[findings.md](findings.md), section 6. **Not measured here:** how long a client waits when the first
upstream does not answer at all (a dead blocker); expect the first attempt to be delayed by the client's
own retry timer and the retry to be answered by Unbound. The blocker's restart (about ten seconds during
list refresh) is a case of this.

**Public fallbacks live in the blocker's `blocker.conf`, not in EdgeOS.** If `server=1.1.1.1` were a
third `server=` line of the front dnsmasq, its position relative to the loopback servers would depend on
how EdgeOS writes `options` and `name-server` lines into the generated file (this was not inspected before
the runbook was written, hence step B0). Inside the blocker's own file the order is ours: Unbound first,
the public resolver only if Unbound fails to answer (with the SERVFAIL and DNSSEC caveats of
[findings.md](findings.md), section 6: a DNSSEC-bogus name is retried on the public resolver). They are
**commented out in the shipped template**: the default is a purely local resolver. For the first trial they
should be on (see the clock-at-boot issue in [operations.md](operations.md)).

**The blocker is not allowed to block its own update.** The updater exempts the host name of every source
URL (`server=/host/127.0.0.1#5335`, which overrides a blocked parent), so a list that lists `raw.githubusercontent.com`
cannot cut its own refresh off.

**No cache in the blocker** (`--cache-size=0`): the front dnsmasq caches, and a second cache would only
duplicate answers and delay the effect of a list change.

**DNSSEC.** Unbound validates. The blocker is run with `--proxy-dnssec` so that it does not strip the `ad`
bit it relays; the stock front dnsmasq 2.85 does strip it for clients (no `--proxy-dnssec` on the front),
so clients see no `ad` flag but never see bogus data either.

## What this does not do

- It does not make the *clients* use it: a device with its own DNS setting (a browser with DNS over HTTPS,
  a phone with a private DNS) bypasses all of it. Redirecting or blocking port 53 and known DoH endpoints
  at the firewall is a separate decision and is not part of this repository.
- IPv6 from the router to the Internet works as before; Unbound is run with `do-ip6: no`, so recursion
  uses IPv4 only. AAAA answers are still resolved and relayed.
- It does not log queries. Unbound is run at `verbosity: 1` and the blocker without `--log-queries`.
- Nothing prevents the owner of a source from listing a name you need: the exemption file
  (`allow.txt`) is the remedy, and the failure mode is a site that does not load, not a router that does
  not work.

## Alternatives considered

| Option | Verdict |
|---|---|
| OpenWrt on the router | excluded by the owner (it replaces EdgeOS and the vendor features in use) |
| Pi-hole FTL on the router | the project's prebuilt `pihole-FTL` covers x86_64, armv6/7/8 and riscv64 (https://docs.pi-hole.net/main/prerequisites/); other architectures mean compiling from source; not attempted |
| AdGuard Home | published for MIPS (a blog post shows it running on an ER-6P); **not evaluated**: the release was not downloaded in this work |
| Technitium DNS | a .NET application; .NET has no MIPS target (see the request in https://github.com/dotnet/runtime/issues/4234); not attempted |
| Unbound alone with `local-zone` lists | not evaluated on the router (see above) |
| Knot Resolver / PowerDNS Recursor | not packaged for the router's userland; a stretch build would be a project of its own |
| Stock dnsmasq as the blocker | works, but with the scan cost: 6.7 ms per unlisted query at 1.2 M entries; usable with a smaller list (under about 400,000 entries the cost is within 3 times of flat) |
| This repository's patched dnsmasq | chosen: same program, 0.2 ms per query at any size, one extra binary to maintain |

## Update schedule: timer, cron or the EdgeOS scheduler

See [operations.md](operations.md), "Why a systemd timer, and the alternatives".
