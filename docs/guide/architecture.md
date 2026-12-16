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
| EdgeOS dnsmasq (stock 2.90, unchanged)   192.168.1.1:53      |
|   DHCP, local names, cache (10,000 entries), strict-order    |
|   server=127.0.0.1#5301   (1st)                              |
|   server=127.0.0.1#5335   (2nd)                              |
+-------------------+-----------------------+------------------+
                    |                       |
        1st         v                       | 2nd (only when the 1st gives no usable answer)
+-----------------------------------+       |
| blocker: upstream dnsmasq, static |       |
|   127.0.0.1:5301, no cache,       |       |
|   --proxy-dnssec, strict-order    |       |
|   local=/blocked.example/ x 1.17M |       |
|   -> NXDOMAIN for listed names    |       |
|   server=127.0.0.1#5335  ---------+---+   |
|   #server=1.1.1.1  (optional)     |   |   |
+-----------------------------------+   |   |
                                        v   v
                         +-----------------------------+
                         | Unbound 1.26.3 (static)     |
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
| blocker | `dnsmasq-blocker`: upstream dnsmasq (2.93-62-g8c43e4d), static, unmodified | 127.0.0.1:5301 | 55 MB resident, 59 MB peak, with 1.19 million names (measured 2026-12-15) | answers NXDOMAIN for listed names, forwards the rest; runs as `nobody` |
| Unbound | Unbound 1.26.3, static, OpenSSL 3.5 built in (v0.1.x: Debian stretch's 1.6.0) | 127.0.0.1:5335 | 12 MB at start, 20 MB after four days in service (1.6.0, measured 2026-12-15); 1.26.3 not yet measured on the router | recursive resolution with DNSSEC validation; runs as `nobody` |
| updater | `blocker-update.sh` | none | peak not measured | rebuilds the list daily, restarts the blocker |

## Why these pieces

**Keep the EdgeOS dnsmasq as the front.** It owns DHCP leases, `static-host-mapping` names and the
firewall's idea of DNS; replacing it means re-implementing the part of EdgeOS that is risky to touch. The
stack therefore plugs in as "an upstream" and can be removed by deleting three `options` lines and restoring
the `name-server` entries.

**A separate blocker instead of a big list inside the front dnsmasq.** The front dnsmasq (2.90 code; it reports 2.85) (a) has the
per-query scan problem ([findings.md](../findings/findings.md); fixed upstream in 9e457b1, which no EdgeOS
release carries) and cannot be replaced in place without fighting the firmware, (b) would be restarted
by every EdgeOS `commit`, and (c) needs a restart to reload a list (`SIGHUP` does not re-read `local=` lines
of `conf-file`). A list refresh restarts only the blocker, and the front keeps serving from its own cache
and falls through to Unbound meanwhile.

**dnsmasq as the blocker, not Unbound's `local-zone`.** The blocker was meant to be the same program already
trusted on the router, with `local=/domain/` giving subtree blocking and exemptions
(`server=/name/ip#port`) for free, and a measured cost (about 50 bytes per entry). Blocking inside Unbound
with a million `local-zone` entries was **not evaluated** on the router; Unbound's zone-tree memory per
entry is not known here.

**Unbound for recursion.** Small and validating. Up to v0.1.1 the kit used Debian stretch's 1.6.0 package,
the newest built for the router's 32-bit big-endian MIPS userland, which ran at about 12 MB resident
(measured); but 1.6.0 lacks years of fixes for issues that *answers from the Internet* can trigger. Since
2026-12-12 the kit builds a current Unbound (1.26.3) statically from pinned release tarballs, with OpenSSL
3.5 LTS and expat built in, by the same cross-toolchain as the blocker ([building.md](building.md)); it runs
under qemu with the router's NSS configuration and no library, and is not yet tested on the router. Either
way it runs as `nobody`, not root, because it parses data from any authoritative server on the Internet
(the LAN-only listening address limits who can *ask*, not who *answers*). The root trust anchor is pinned
and needs a manual step at a root key rollover ([operations.md](operations.md)). Decision records:
[0009](../decisions/0009-static-unbound.md), which supersedes [0004](../decisions/0004-unbound-stretch-packages.md).

**Order and failure.** The blocker is first so that every query is filtered; Unbound is second so that a
dead or restarting blocker degrades to "no blocking" instead of "no DNS". Under `strict-order`, dnsmasq
tries servers in the configured order and moves down when a server gives no answer; the observed behaviour
for SERVFAIL (immediate retry on the next server, only for clients without EDNS) is in
[findings.md](../findings/findings.md), section 6. **Not measured here:** how long a client waits when the first
upstream does not answer at all (a dead blocker); expect the first attempt to be delayed by the client's
own retry timer and the retry to be answered by Unbound. The blocker's restart (about ten seconds during
list refresh) is a case of this.

**Public fallbacks live in the blocker's `blocker.conf`, not in EdgeOS.** If `server=1.1.1.1` were a
third `server=` line of the front dnsmasq, its position relative to the loopback servers would depend on
how EdgeOS writes `options` and `name-server` lines into the generated file (this was not inspected before
the runbook was written, hence step B0). Inside the blocker's own file the order is ours: Unbound first,
the public resolver only if Unbound fails to answer (with the SERVFAIL and DNSSEC caveats of
[findings.md](../findings/findings.md), section 6: a DNSSEC-bogus name is retried on the public resolver). They are
**commented out in the shipped template**: the default is a purely local resolver. For the first trial they
should be on (see the clock-at-boot issue in [operations.md](operations.md)).

**The blocker is not allowed to block its own update.** The updater exempts the host name of every source
URL (`server=/host/127.0.0.1#5335`, which overrides a blocked parent), so a list that lists `raw.githubusercontent.com`
cannot cut its own refresh off.

**No cache in the blocker** (`--cache-size=0`): the front dnsmasq caches, and a second cache would only
duplicate answers and delay the effect of a list change.

**Privileges.** Both daemons are started by systemd as `nobody` and never hold root. The blocker is a
static glibc binary that cannot resolve user names on this firmware, so it is passed `--user= --group=`
and drops nothing itself ([building.md](building.md#static-glibc-and-nss)). Both listen on unprivileged
loopback ports. They share the user `nobody`, which modern systemd warns about (a compromise of one can
affect the other); a dedicated user created by the boot hook is the next step if that matters to you
([0006](../decisions/0006-unprivileged-daemons.md)).

**The router's own lookups are not part of the chain.** EdgeOS processes (NTP, the updater's downloads)
resolve through `/etc/resolv.conf`, which on a router whose WAN gets DNS servers by DHCP lists those
servers (the ISP box). That is a non-validating path independent of this stack, which matters at boot:
the router may start with its clock years off, DNSSEC validation fails until NTP has corrected it, and NTP
can only correct it if its server names resolve. Check `cat /etc/resolv.conf` on your router before
relying on this ([operations.md](operations.md), "Clock at boot").

**DNSSEC.** Unbound validates. The blocker is run with `--proxy-dnssec` so that it does not strip the `ad`
bit it relays; the stock front dnsmasq 2.85 does strip it for clients (no `--proxy-dnssec` on the front),
so clients see no `ad` flag but never see bogus data either.

## What this does not do

- It does not make the *clients* use it: a device with its own DNS setting (a browser with DNS over HTTPS,
  a phone with a private DNS) bypasses all of it. Redirecting or blocking port 53 and known DoH endpoints
  at the firewall is a separate decision and is not part of this repository.
- IPv6 from the router to the Internet works as before; Unbound is run with `do-ip6: no`, so recursion
  uses IPv4 only. AAAA answers are still resolved and relayed.
- It does not inspect **CNAME chains**. A tracker served as `metrics.example-shop.com CNAME tracker.example`
  (CNAME cloaking) passes, because dnsmasq matches only the query name, not the targets of the answer.
  Pi-hole's FTL checks every name in the chain by default ("deep CNAME inspection"), so moving from a Pi-hole
  to this stack loses that. A pending upstream series (`--blocklist`, patch 3/3) would add it to dnsmasq
  ([upstream/README.md](../../upstream/README.md)).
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
| Knot Resolver / PowerDNS Recursor | not packaged for the router's userland; a static build would be a project of its own (more dependencies than Unbound) |
| Stock EdgeOS dnsmasq (2.85) as the blocker | works, but with the scan cost: 6.7 ms per unlisted query at 1.2 M entries; usable with a smaller list (under about 400,000 entries the cost is within 3 times of flat) |
| A patched dnsmasq 2.91 (this project, 2026-12-10) | measured 0.2 ms per query at any size on the router; superseded by upstream's own fix before it was sent ([upstream/dnsmasq/README.md](../../upstream/dnsmasq/README.md)) |
| Upstream dnsmasq with 9e457b1, static | **chosen**: same program, no local patch, upstream security fixes; one extra binary to rebuild when upstream releases |

## Update schedule: timer, cron or the EdgeOS scheduler

See [operations.md](operations.md), "Why a systemd timer, and the alternatives".
