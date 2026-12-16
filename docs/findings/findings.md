# Findings

What was measured while building a router-local recursive resolver with a million-entry blocklist on an
Ubiquiti EdgeRouter 6P, and what each number rests on. How every figure was collected, and how to
reproduce it, is in [methodology.md](methodology.md).

> **Status, 2026-12-16.** Findings 1 and 2 stand, except the "knee" of finding 1, which belonged to that list
> (section 8). Finding 3 (our fix) is **superseded**: upstream dnsmasq had fixed the same scan in commit
> 9e457b1 (2026-11-28) before we found it; the blocker is now built from unmodified upstream (section 7), and
> on the router it costs 160 to 230 µs per query at every list size (section 8). Finding 5's patch is superseded by configuration. Our patch, its write-up
> and the unsent mailing-list post are archived in [upstream/dnsmasq/archive/](../../upstream/dnsmasq/archive/2026-12-lookup-domain-next-diff/).
> Since 2026-12-12 the stack serves the owner's LAN (findings 9 and 10).

## Summary

1. A stock dnsmasq (2.85 on EdgeOS 3.0.1, and 2.91 built from source) spends **6.7 ms of CPU per query for
   a name that is not on a 1.2 million entry `local=` list**, against 0.17 ms with a 1,000 entry list. On that
   list the cost rose steeply between 400,000 and 600,000 entries; on another it rises almost linearly from
   200,000 (section 8): where it rises depends on the list.
2. The cause is a **linear scan in `lookup_domain()`** (`src/domain-match.c`): after the binary search fails
   at one suffix length, the code walks every following array entry of the same length to find the next
   shorter length. With a million entries that is tens of thousands of entries per query. The loop is the
   same in dnsmasq 2.85, 2.91, 2.92 and 2.93.
3. **A 40-line patch removed the scan** (a table of "next index with a different length", built once when the
   server array is sorted). Replies were identical on every query tested; the cost dropped to **0.2 ms per
   query, flat from 1,000 to 1.2 million entries, 33 times lower than stock**, and memory was unchanged.
   *Superseded:* upstream commit 9e457b1 (a binary search for the next shorter length) fixed the same scan
   on 2026-11-28; it gives identical replies and the same CPU as our patch on x86 (section 7).
4. Memory is not the limit: **about 50 bytes per entry**, 60 MB peak for 1.2 million entries, on a router
   with 840 MB available.
5. A statically linked glibc cannot use the router's NSS modules: `getpwnam("nobody")` in dnsmasq's
   privilege drop aborts on a router whose `nsswitch.conf` says `compat`. A second patch accepted numeric
   user and group ids; *superseded* by `--user= --group=` (both empty: no lookup at all) with systemd
   starting the daemon as `nobody` (section 7).
6. Side findings: the EdgeOS dnsmasq ("2.85", 2.90 code) under `strict-order` retries a SERVFAIL on the next server at once for
   clients that send no EDNS OPT, and sends the client nothing when the last server fails; Unbound 1.6.0
   from Debian stretch runs in 12 MB at start on the router (20 MB after four days in service) and validates
   DNSSEC.
7. **Check upstream's master before writing a fix.** The scan had been reported and fixed upstream twelve days
   before we found it; we had checked the release tarballs only. Upstream master (2.93-62-g8c43e4d), built
   from a signed commit with no local patch, is now the blocker (section 7).
8. **Upstream's build on the router** (section 8): **160 to 230 µs per unlisted query from 1,000 to 1,174,320
   entries; stock 2.85 on the same list, in the same run, reached 6,690 µs (29 times more).** 58.6 MB peak.
9. **Upstream master under `strict-order` sends no reply when its last server answers SERVFAIL or REFUSED**
   (section 6; sandbox and router, 2026-12-12; reported upstream as
   [2026q4/018677](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018677.html)). In this
   stack the blocker therefore never returns SERVFAIL: the client waits for its own retry.
10. **In production** (the owner's LAN, 2026-12-12 to 15, v0.1.1 kit; [journal 06](../journal/06-phase-b-and-a-current-unbound.md)):
    about 1.1 queries per second on average, no restart; Unbound 1.6.0 failed 1.08 % of the blocker's
    queries on the first day and on the fourth, a public fallback (DNS4EU) answered 38 % of those, a second
    one (Cloudflare) none in 262 tries; blocker 55 MB resident, Unbound 20 MB.

## Hardware and software under test

| | |
|---|---|
| Router | Ubiquiti EdgeRouter 6P, Cavium Octeon III, 4 cores at 1 GHz, 973 MB RAM (about 840 MB available), no swap, 4 GB eMMC |
| Firmware | EdgeOS 3.0.1: Debian 9.13 (stretch) userland, glibc 2.24, systemd 232, BusyBox 1.27.2, mawk, no `dig`, no `timeout` |
| Kernel / userland | 64-bit mips64 kernel, 32-bit big-endian o32 MIPS32r2 userland; no memory cgroup controller |
| Router's dnsmasq | stock EdgeOS build, reports 2.85; its package is `2.90-2+t5862402.er.3.0.1`, Debian's 2.90 rebuilt by Ubiquiti (read 2026-12-12; copyright 2024 and the 2.88-style statistics agree). "2.85" in this repository names that build |
| Built from source | dnsmasq 2.91 (release tarball, signature verified), static, cross-compiled with gcc 12.4 and glibc 2.39 |
| Sandbox | x86-64 Linux VM, 2 cores; native builds, and qemu-user for the MIPS binaries |
| Test list | 1,204,481 distinct names exported from a household Pi-hole's adlists (private, not in this repository; `bench/` scripts take any list); 1,172,282 entries after the builder drops names covered by a listed parent |

## 1. The per-query cost of a large `local=` list

Measured on the router with `bench/dm-knee-test.sh`: for each list size, a throwaway dnsmasq loads the
first N names as `local=/name/`, then answers 1,000 queries for names that are **not** on the list
(`u1.zz-probe.example.net` ... `u1000...`), and the daemon's own CPU time (user + system, from
`/proc/PID/stat`) is divided by 1,000. Unlisted names are the common case and the worst case: a listed
name stops the search early.

| Entries | Stock 2.85: CPU per query (user / system) | Stock 2.85: peak RSS | Patched 2.91 ("r3"): CPU per query (user / system) | Patched: peak RSS |
|---:|---:|---:|---:|---:|
| 1,000 | 170 µs (100 / 70) | 3.5 MB | 160 µs (60 / 100) | not measured (artefact) |
| 200,000 | 190 µs (80 / 110) | 13.1 MB | 180 µs (120 / 60) | 10.7 MB |
| 400,000 | **470 µs** (330 / 140) | 23.0 MB | 190 µs (130 / 60) | 20.7 MB |
| 600,000 | **2,150 µs** (2,010 / 140) | 32.6 MB | 190 µs (90 / 100) | 30.2 MB |
| 800,000 | **3,550 µs** (3,400 / 150) | 42.6 MB | 180 µs (60 / 120) | 40.1 MB |
| 1,000,000 | **4,730 µs** (4,530 / 200) | 52.5 MB | 190 µs (100 / 90) | 50.0 MB |
| 1,204,481 | **6,710 µs** (6,520 / 190) | 62.6 MB | 200 µs (90 / 110) | 60.1 MB |

Reading the table:

- The floor of about 170 µs is the system-call cost of receiving and answering one UDP query on this
  core, not lookup work. The patched binary sits on that floor at every size.
- Stock dnsmasq's extra cost is almost entirely **user time**: it is computation, not paging (zero minor
  and major page faults in every row).
- The knee is between 400,000 and 600,000 entries. Why exactly there is **not established**: a plausible
  but untested explanation is that the scanned run of array entries stops fitting in the data cache of
  the Octeon core. *Corrected on 2026-12-11:* on the list of section 8 there is no knee (the cost rises almost
  linearly from 200,000 entries), so the knee was a property of this list and of the order in which the
  benchmark takes its first N names; the cache explanation has no support left.
- The 1,000-entry patched peak RSS of 4 kB is a measurement artefact and is ignored. It recurred with
  upstream's static build (section 8), where the probable cause is given; the first explanation written here
  ("the daemon had not yet touched its memory") was a guess and is withdrawn.
- Everything above is from one router and one list. Timer resolution is the kernel tick (10 ms) over
  1,000 queries, so figures are good to about 10 µs.

What this means for one household: its Pi-hole database showed 45,000 to 66,000 queries per day over a
week (mean 0.65 per second) and a busiest second of 90 queries. At 6.7 ms per query stock dnsmasq would
use under 0.5 % of one core on average, so **stock dnsmasq would have worked on average load**. In the
busiest second the arithmetic is 90 x 6.7 ms = 0.6 s of single-threaded work, so the last query of a burst
would wait most of a second. That is a latency and headroom argument, not an outage argument; it was
enough to prefer the patched build when the cost of carrying a patch was a 40-line change.

## 2. Root cause

`lookup_domain()` looks for the longest suffix of the query that is a configured domain, in an array
sorted by decreasing domain length. When the binary search for the current suffix ends because the
query sorts after the entry `try`, the code must find the next shorter domain length, and does so with:

```c
ssize_t len, old = daemon->serverarray[try]->domain_len;
while (++try != daemon->serverarraysz)
  {
    if (old != (len = daemon->serverarray[try]->domain_len))
      {
        crop_query = qlen - len;
        break;
      }
  }
```

That walks every following entry of the same length. The comment above it explains why starting at
`try+1` is not enough, but the walk is linear in the number of entries of that length.

Counters added to `lookup_domain()` (the instrumentation patch, archived in `upstream/dnsmasq/archive/`, run on a
1,172,276 entry list with dnsmasq 2.91, deterministic and reproducible with
[`dnsmasq-lookup-scan.md`](../../upstream/dnsmasq/archive/2026-12-lookup-domain-next-diff/dnsmasq-lookup-scan.md)):

| Query | suffix attempts | binary-search comparisons | array entries walked by the scan |
|---|---:|---:|---:|
| `x.co` | 3 | 26 | 5 |
| `nodots` (no dot) | 2 | 32 | 414 |
| `google.com` | 3 | 40 | 30,641 |
| `github.com` | 3 | 40 | 31,020 |
| `www.google.com` | 4 | 60 | 34,521 |
| `u1.zz-probe.example.net` | 5 | 83 | 44,068 |
| `www.wikipedia.org` | 4 | 62 | 8,611 |
| `fr.wikipedia.org` | 4 | 62 | 61,360 |
| `cdn.jsdelivr.net` | 4 | 61 | 106,760 |
| `api.openstreetmap.org` | 4 | 64 | 119,903 |
| `www.lemonde.fr` | 4 | 60 | 26,587 |

The binary search itself costs 26 to 83 comparisons; the scan costs thousands to hundreds of thousands of
entry reads. Per entry the scan costs about 3 ns in the sandbox and an implied 150 ns on the router
(6.5 ms of user time over the 44,068 entries of the probe name): the entries are separate heap objects
reached through a pointer array, so the walk is bound by memory latency (inferred), which the router's 1 GHz
Octeon III core hides much less well than an x86 core. *Corrected 2026-12-11:* this sentence called the core
"in-order"; that was never verified ([Marvell's product brief](https://www.marvell.com/content/dam/marvell/en/public-collateral/embedded-processors/marvell-infrastructure-processors-octeon-iii-cn70xx-71xx-ap-product-brief-2019.pdf) does not say; [press coverage](https://www.electronicdesign.com/digital-ics/48-core-mips64-chip-accelerates-enterprise-networks) of the larger Octeon III parts speaks of out-of-order execution).

The loop is unchanged in dnsmasq 2.92 and 2.93 (checked in the release tarballs; 2.93 is the current
release). The 2.86 announcement states that lookup time for `local=` lists grows with the logarithm of the
number of domains; that holds for the binary search, not for this scan.

## 3. The fix and its equivalence

Patch `0002-lookup-next-diff.patch` (and the git-format version prepared for upstream; both archived): after the array is
sorted in `build_server_array()`, fill `next_diff[i]` with the index of the first entry after `i` whose
`domain_len` differs from that of entry `i` (the array size if there is none), 4 bytes per entry; in
`lookup_domain()` use `next_diff[try]` instead of the walk. The original loop stays as a fallback if the
table could not be allocated or its size does not match the array. The table holds exactly the index the
loop stops at, so behaviour is unchanged.

Checked by `build/dnsmasq/tests/equiv_test.py`, which starts two builds on the same configuration and compares
**complete replies** (everything but the query id):

- Native x86-64, unpatched 2.91 against patched, 1,172,276 entries, 25,431 queries (listed names,
  subdomains of listed names, parents of listed names, random two-label and deep names, names of every
  length 1 to 119, popular names): identical rcodes (NXDOMAIN 12,004, REFUSED 13,427), 0 differences.
- Cross-built MIPS static binary under qemu-user, 150,000-entry subset, 26,286 queries: identical to the
  previous build, 0 differences.
- Rebased onto dnsmasq 2.93 (the upstream version of the patch), same list plus
  `build/dnsmasq/tests/extra.conf` (`address=`, a wildcard `local=/*wild.example/`, nested `server=` and
  `local=`, short domains such as `a.fr`, a `lan` rule), 25,430 queries: identical rcodes (NXDOMAIN 12,006,
  REFUSED 13,424), and for the 60 names around the `extra.conf` entries, A and AAAA, **complete replies
  identical**: 0 differences in the final run of the shipped script.

Not covered: wildcard domains combined with the `--server` forwarding of a listed parent in real
upstream traffic, DNSSEC-validating configurations, and `--address=/#/`. The change touches only the
choice of the next suffix length, so these paths are reached unchanged, but they were not exercised.

## 4. Results with the patch, on the router

(Table in section 1.) At 1,204,481 entries: 200 µs per unlisted query against 6,710 µs, 33 times lower;
peak RSS 60.1 MB against 62.6 MB; the 4.7 MB `next_diff` table does not show in the peak (possibly
because it reuses memory freed by the sort's temporary buffer; unverified). Loading the 1.17 million
entry blocklist takes about 10 seconds, during which the service answers nothing, which is why the front
dnsmasq lists Unbound as a second server (see [architecture.md](../guide/architecture.md)).

A real blocklist is not the only way to meet the problem: any configuration with a large number of
`server=/domain/` or `address=/domain/` lines goes through the same function.

### Sandbox timings, for scale only

The sandbox is a shared 2-core VM and its timings vary between runs, so only the router figures and the
deterministic scan counts are cited as results. For the record, `equiv_test.py` on native x86-64 measured
the CPU per unlisted query as follows:

| Run | Unpatched | Patched |
|---|---:|---:|
| 2.91, list only (first run) | 327 µs | 20 µs |
| 2.91 unpatched against 2.93 unpatched, list only (same session) | 240 µs | 263 µs |
| 2.93 with `extra.conf` (one wildcard entry), first run | 2,493 µs | 63 µs |
| 2.93 with `extra.conf`, final run | 2,930 µs | 63 µs |

**One wildcard entry makes the unpatched cost about ten times worse** (2,493 to 2,930 µs with `extra.conf`,
which contains `local=/*wild.example/`, against about 260 µs without it): with a wildcard domain
configured, `lookup_domain()` steps the suffix one character at a time instead of one label at a time
(per the comment in the source), and every step that misses repeats the scan. This amplification was
measured in the sandbox only.

## 5. Static glibc and the router's NSS

The first static build aborted at start on the router. Cause: dnsmasq drops privileges with
`getpwnam("nobody")` and `getgrnam("dip")`; a static glibc 2.39 resolves them through the router's
`nsswitch.conf` (`passwd: compat`, `group: compat`), which makes it `dlopen` `libnss_compat`, which cannot
work in a static binary. The sandbox test had passed because its `nsswitch.conf` said `files`.
`0001-numeric-ids.patch` made the lookups accept numeric strings, and the build defaulted the user and
group to 65534 (superseded: section 7). Lesson: test a static binary against the target's NSS configuration, not the build host's.

## 6. Side findings

- **The EdgeOS dnsmasq ("2.85", 2.90 code), `strict-order`, SERVFAIL.** Observed on the wire (tcpdump on the router, 2026-12-03):
  with no EDNS OPT in the exchange, a SERVFAIL from server 1 is retried on server 2 within 0.3 ms, with the
  same query id and source port; with an OPT present the SERVFAIL is relayed to the client. After the last
  server fails the client gets no reply at all. Consequences for this design: a DNSSEC-bogus name makes
  the client wait for its own timeout instead of receiving SERVFAIL, and public fallbacks, if configured,
  receive such names. Newer dnsmasq retries on SERVFAIL and REFUSED in general (see the thread
  linked in the archived [dnsmasq-discuss-post.md](../../upstream/dnsmasq/archive/2026-12-lookup-domain-next-diff/dnsmasq-discuss-post.md)).
- **Upstream master `8c43e4d`, `strict-order`, SERVFAIL from the last server: no reply.** Measured in the
  sandbox (2026-12-12; the blocker's MIPS build under qemu, its command-line options, fake upstreams that
  answer SERVFAIL or an A record, `drill` with and without EDNS): with `strict-order` and one server answering
  SERVFAIL, the client got no reply to any of its three tries, with or without EDNS; with two such servers,
  the same; without `strict-order`, SERVFAIL came back in 5 to 8 ms. A SERVFAIL followed by a server that
  answers is handled as intended (the answer comes back, both with and without EDNS). In the code
  (`src/forward.c`): `reply_query` re-sends a SERVFAIL through `forward_query` with no client socket
  (`udpfd == -1`); at the last server, `strict-order` jumps to `reply`, which sends only `if (udpfd != -1)`
  (lines 1276-1283, 494-512 and 589-590 at `8c43e4d`). That code dates from 2561f9f
  ("Fix confusion in DNS retries and --strict-order", 2021-09-27); master had nothing newer on 2026-12-12.
  Consequence: the blocker, which runs with `strict-order`, has never returned SERVFAIL. A name Unbound
  cannot answer (and, with fallbacks, that none of them can) costs the client one timeout, then the front
  end's retry goes to Unbound directly. On the router (2026-12-12): `drill` to the blocker for
  `sigfail.verteiltesysteme.net` got no reply in three tries (15 s); `dig` through the front end timed out
  once, then got SERVFAIL from its second try, 5.0 s in all (its "Query time: 0 msec" is the last try's).
  REFUSED behaves the same, and a native x86-64 build of `8c43e4d` too. Not reported on dnsmasq-discuss
  (2021q1 to 2026q4 checked on 2026-12-12); reported the same day,
  [2026q4/018677](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018677.html) ([draft and evidence](../../upstream/dnsmasq/strict-order-servfail/report.md)).
- **Unbound 1.6.0-3+deb9u2 (stretch, mips) on the router.** Runs from the extracted packages with
  `LD_LIBRARY_PATH`, about 12 MB resident at rest. Validates DNSSEC (AD flag on signed names, SERVFAIL on a
  deliberately broken zone). Debian's 1.6.0 enables the remote-control socket by default and fails
  without the keys: `remote-control: control-enable: no` is required. The root trust anchor is pinned as a
  DS record (KSK-2024, key tag 38696): see [operations.md](../guide/operations.md) for the rollover implication.
- **A failing source must not stop the router.** HaGeZi's "Multi" list in hosts form was returning
  HTTP 403 from jsDelivr ("Package size exceeded the configured limit of 150 MB") while the Pi-hole kept
  serving a stale cached copy. The updater of this repository keeps the last good copy of every source
  and refuses a build whose size changes too much.

## What was not established

- Why the knee is where it is (cache effects are a hypothesis).
- Whether Leonid Evdokimov's patch series, announced on dnsmasq-discuss in 2024, removes this scan: moot
  since 9e457b1.
- ~~Whether the scan has been reported before.~~ It had: dnsmasq-discuss 2026q4/018649 (2026-11-28), applied
  as 9e457b1 (section 7).
- The behaviour of the blocker with a list in the 1.6 million entry range: extrapolation from the
  per-entry memory figure gives about 80 MB; not run.
- Any figure for listed (blocked) names; the scripts measure them but they are not part of the argument.

## 7. Upstream had fixed it first (2026-12-11)

**What happened.** On 2026-11-28 a contributor reported the same scan on dnsmasq-discuss (ARMv8 router,
413,368 `local=` entries, CPU spikes of seconds; [2026q4/018649](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018649.html))
with a patch replacing the walk by a binary search for the next shorter length; Simon Kelley committed it on
2026-11-29 and announced it on 2026-11-30 ([018657](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018657.html)), as commit
`9e457b1`. Our finding (2026-12-10) was independent and later. We had compared the loop with the 2.92 and
2.93 **release tarballs** only; the fix was in master, unreleased.

**Comparison.** Native x86-64 builds (sandbox), `build/dnsmasq/tests/equiv_test.py` on the list built by the
updater on 2026-12-11 (1,174,077 entries) plus `build/dnsmasq/tests/extra.conf`, 25,523 queries (rcodes)
and 120 whole replies (A and AAAA around the `extra.conf` entries):

| Pair | Differences | CPU per unlisted query |
|---|---:|---:|
| 2.93 (unpatched) vs master `8c43e4d` | 0 | 2,097 µs vs 57 µs |
| 2.91 + our `next_diff` patch vs master `8c43e4d` | 0 | 43 µs vs 43 µs |

So upstream's fix is equivalent to ours in behaviour and, on x86, in cost. On the router the binary search
costs about 15 scattered reads per missed suffix where our table cost one; against the tens of thousands of
reads of the original scan that should be invisible, but it was a **prediction until `bench/dm-knee-test.sh`
was rerun on the router with the new binary**. *Confirmed on 2026-12-11:* 160 to 230 µs at every size (section 8).

**The static-glibc problem without a patch.** `opt_string_alloc()` in `src/option.c` returns NULL for an empty
argument, so `--user= --group=` leaves dnsmasq with no user name and `group_set` true: it calls neither
`getpwnam()` nor `getgrnam()`. Checked under qemu-user with the cross-built binary and an `nsswitch.conf`
of `passwd: compat` / `group: compat` (the router's): the default user fails ("unknown user or group: nobody");
with both options empty, run as uid 65534, `qemu -strace` shows that the binary opens only its configuration
file, `/dev/null`, `/dev/urandom` and `/proc/self/fd`, and it answers NXDOMAIN for a listed name and its
subdomain. Privileges are now dropped by systemd (`User=nobody`), which uses the router's NSS normally.

**The binary.** Built by `build/dnsmasq/build-static.sh` from upstream commit
`8c43e4da4c92fab144c04d9805d76cd95bc18fab` (2.93-62-g8c43e4d), whose OpenPGP signature verifies against Simon
Kelley's key: static, o32 big-endian MIPS32r2 (ELF flags `0x70001007`, as the router's own binaries),
SHA-256 `e78c4119680011b980bad0d8937fb50798f5752950c334623aaca89e02082ea7`, reproducible (two builds in separate
directories of the sandbox, and GitHub's CI runner, gave the same bytes; checked by hashing the CI artifact). Besides the scan fix, it carries the post-2.93 security fixes
([upstream/dnsmasq/README.md](../../upstream/dnsmasq/README.md)).

## 8. Upstream's fix on the router (2026-12-11)

**Measured** on the router on 2026-12-11 between 16:59 and 17:08 CET, by `tests/router-acceptance.sh`, which
runs `bench/dm-knee-test.sh` (method as in section 1) on the list the updater had just built: 1,174,320
entries from five public lists (StevenBlack, OISD big, AdGuard DNS via firebog, HaGeZi multi and TIF). Both
binaries on the same list, back to back, at `nice 19`, with the stack running beside them:

| Entries | EdgeOS 2.85: CPU per query (user / system) | 2.85: peak RSS | Master `8c43e4d`: CPU per query (user / system) | Master: peak RSS |
|---:|---:|---:|---:|---:|
| 1,000 | 180 µs (100 / 80) | 1.5 MB | 160 µs (80 / 80) | 4 kB (artefact) |
| 200,000 | 1,110 µs (920 / 190) | 13.1 MB | 200 µs (40 / 160) | 10.9 MB |
| 400,000 | 1,940 µs (1,780 / 160) | 22.9 MB | 210 µs (50 / 160) | 20.7 MB |
| 600,000 | 3,380 µs (3,140 / 240) | 32.6 MB | 220 µs (110 / 110) | 30.5 MB |
| 800,000 | 4,630 µs (4,500 / 130) | 42.5 MB | 220 µs (120 / 100) | 40.3 MB |
| 1,000,000 | 5,750 µs (5,480 / 270) | 52.5 MB | 220 µs (120 / 100) | 50.3 MB |
| 1,174,320 | **6,690 µs** (6,540 / 150) | 60.7 MB | **230 µs** (110 / 120) | 58.6 MB |

Reading the table:

- **The prediction of section 7 holds on the Octeon:** upstream's binary search costs 160 to 230 µs per
  unlisted query at every size, 29 times less than the stock build at full size. The rise from 160 to 230 µs is
  seven ticks of the 10 ms kernel clock over 1,000 queries: near the resolution of the method; whether it is
  the extra reads of the binary search (section 7) is **not established**.
- **Against our table-based fix** (section 1, 2026-12-10, the earlier list): 160 to 200 µs there, 160 to 230 µs
  here. The gap, at most three ticks over 1,000 queries, is between different lists, days and dnsmasq bases,
  so the binary search's extra reads (about 15 per missed suffix against one) have **no measurable cost** on
  this router at this resolution. A null result, and the reason the table is not proposed upstream.
- **The stock figure reproduces:** 6,690 µs at 1,174,320 entries against 6,710 µs at 1,204,481 on the earlier
  list (section 1), measured on another day.
- **The knee does not:** on this list the stock cost rises almost linearly from 200,000 entries (about 5.5 µs
  per 1,000 entries), where the earlier list stayed near the floor until 400,000. The benchmark takes the
  first N names of the file; this file is the updater's output and the earlier one a Pi-hole export, so the
  subsets differ. Section 1 is corrected accordingly.
- **Memory:** 58.6 MB at 1,174,320 entries, 50 bytes per entry, as before. In service the same day: the blocker
  54 to 59 MB resident, Unbound 11.8 MB; 778 MB of the router's memory still available.
- **The 4 kB peak at 1,000 entries** (static binaries only; the dynamic 2.85 shows 1.5 MB) is probably an
  accounting artefact of the 4.9 kernel, **inferred, not tested**: it counts a thread's resident pages in a
  per-thread counter and folds it into the process total, which `/proc/PID/status` reports, only "once per 64
  page faults" ([mm/memory.c, v4.9](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/mm/memory.c?h=v4.9#n165)).
  A static binary with a small list may take fewer faults than that (each fault on its text can map 16 pages),
  while a dynamic one, or a large list, takes many more.

**Also measured in the same run:** the release binary is the published one (SHA-256 `e78c4119...`); both
daemons run as uid and gid 65534; the updater, under systemd, fetched five sources, built the list in 216 s and
restarted the blocker; the EdgeOS dnsmasq kept its process and configuration throughout. The self-test did not
run in that run (a variable left in the operator's shell); it ran in a third, at 17:35 CET with the corrected
kit, and passed every check: DNSSEC validation through Unbound (`ad` on a signed name, SERVFAIL on a broken
signature), NXDOMAIN for listed names and a subdomain of one, NOERROR for an allowlisted and an unlisted name,
the router's own resolver unaffected ([journal 05](../journal/05-first-router-install.md)).

