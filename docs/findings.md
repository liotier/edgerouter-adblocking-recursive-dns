# Findings

What was measured while building a router-local recursive resolver with a million-entry blocklist on an
Ubiquiti EdgeRouter 6P, and what each number rests on. How every figure was collected, and how to
reproduce it, is in [methodology.md](methodology.md). The upstream-facing write-up of finding 2 is
[dnsmasq-lookup-scan.md](dnsmasq-lookup-scan.md); the draft mailing-list post is
[dnsmasq-discuss-post.md](dnsmasq-discuss-post.md).

## Summary

1. A stock dnsmasq (2.85 on EdgeOS 3.0.1, and 2.91 built from source) spends **6.7 ms of CPU per query for
   a name that is not on a 1.2 million entry `local=` list**, against 0.17 ms with a 1,000 entry list. The cost
   rises steeply between 400,000 and 600,000 entries.
2. The cause is a **linear scan in `lookup_domain()`** (`src/domain-match.c`): after the binary search fails
   at one suffix length, the code walks every following array entry of the same length to find the next
   shorter length. With a million entries that is tens of thousands of entries per query. The loop is the
   same in dnsmasq 2.85, 2.91, 2.92 and 2.93.
3. **A 40-line patch removes the scan** (a table of "next index with a different length", built once when the
   server array is sorted). Replies are identical on every query tested; the cost drops to **0.2 ms per
   query, flat from 1,000 to 1.2 million entries, 33 times lower than stock**, and memory is unchanged.
4. Memory is not the limit: **about 50 bytes per entry**, 60 MB peak for 1.2 million entries, on a router
   with 840 MB available.
5. A statically linked glibc cannot use the router's NSS modules: `getpwnam("nobody")` in dnsmasq's
   privilege drop aborts on a router whose `nsswitch.conf` says `compat`. A second patch accepts numeric
   user and group ids.
6. Side findings: dnsmasq 2.85 under `strict-order` retries a SERVFAIL on the next server at once for
   clients that send no EDNS OPT, and sends the client nothing when the last server fails; Unbound 1.6.0
   from Debian stretch runs in about 12 MB on the router and validates DNSSEC.

## Hardware and software under test

| | |
|---|---|
| Router | Ubiquiti EdgeRouter 6P, Cavium Octeon III, 4 cores at 1 GHz, 973 MB RAM (about 840 MB available), no swap, 4 GB eMMC |
| Firmware | EdgeOS 3.0.1: Debian 9.13 (stretch) userland, glibc 2.24, systemd 232, BusyBox 1.27.2, mawk, no `dig`, no `timeout` |
| Kernel / userland | 64-bit mips64 kernel, 32-bit big-endian o32 MIPS32r2 userland; no memory cgroup controller |
| Router's dnsmasq | stock EdgeOS build, reports 2.85 |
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
  the Octeon core.
- The 1,000-entry patched peak RSS of 4 kB is a measurement artefact (the daemon had not yet touched its
  memory when sampled) and is ignored.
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

Counters added to `lookup_domain()` (the instrumentation patch in `dnsmasq/patches/`, run on a
1,172,276 entry list with dnsmasq 2.91, deterministic and reproducible with
[`dnsmasq-lookup-scan.md`](dnsmasq-lookup-scan.md)):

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
reached through a pointer array, so the walk is bound by memory latency, which an in-order 1 GHz core
hides much less well than an x86 core.

The loop is unchanged in dnsmasq 2.92 and 2.93 (checked in the release tarballs; 2.93 is the current
release). The 2.86 announcement states that lookup time for `local=` lists grows with the logarithm of the
number of domains; that holds for the binary search, not for this scan.

## 3. The fix and its equivalence

Patch `0002-lookup-next-diff.patch` (and the git-format version for upstream in `upstream/`): after the array is
sorted in `build_server_array()`, fill `next_diff[i]` with the index of the first entry after `i` whose
`domain_len` differs from that of entry `i` (the array size if there is none), 4 bytes per entry; in
`lookup_domain()` use `next_diff[try]` instead of the walk. The original loop stays as a fallback if the
table could not be allocated or its size does not match the array. The table holds exactly the index the
loop stops at, so behaviour is unchanged.

Checked by `dnsmasq/tests/equiv_test.py`, which starts two builds on the same configuration and compares
**complete replies** (everything but the query id):

- Native x86-64, unpatched 2.91 against patched, 1,172,276 entries, 25,431 queries (listed names,
  subdomains of listed names, parents of listed names, random two-label and deep names, names of every
  length 1 to 119, popular names): identical rcodes (NXDOMAIN 12,004, REFUSED 13,427), 0 differences.
- Cross-built MIPS static binary under qemu-user, 150,000-entry subset, 26,286 queries: identical to the
  previous build, 0 differences.
- Rebased onto dnsmasq 2.93 (the upstream version of the patch), same list plus
  `dnsmasq/tests/extra.conf` (`address=`, a wildcard `local=/*wild.example/`, nested `server=` and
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
dnsmasq lists Unbound as a second server (see [architecture.md](architecture.md)).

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
`0001-numeric-ids.patch` makes the lookups accept numeric strings, and the build defaults the user and
group to 65534. Lesson: test a static binary against the target's NSS configuration, not the build host's.

## 6. Side findings

- **dnsmasq 2.85, `strict-order`, SERVFAIL.** Observed on the wire (tcpdump on the router, 2026-12-03):
  with no EDNS OPT in the exchange, a SERVFAIL from server 1 is retried on server 2 within 0.3 ms, with the
  same query id and source port; with an OPT present the SERVFAIL is relayed to the client. After the last
  server fails the client gets no reply at all. Consequences for this design: a DNSSEC-bogus name makes
  the client wait for its own timeout instead of receiving SERVFAIL, and public fallbacks, if configured,
  receive such names. Newer dnsmasq retries on SERVFAIL and REFUSED in general (see the thread
  linked in [dnsmasq-discuss-post.md](dnsmasq-discuss-post.md)).
- **Unbound 1.6.0-3+deb9u2 (stretch, mips) on the router.** Runs from the extracted packages with
  `LD_LIBRARY_PATH`, about 12 MB resident at rest. Validates DNSSEC (AD flag on signed names, SERVFAIL on a
  deliberately broken zone). Debian's 1.6.0 enables the remote-control socket by default and fails
  without the keys: `remote-control: control-enable: no` is required. The root trust anchor is pinned as a
  DS record (KSK-2024, key tag 38696): see [operations.md](operations.md) for the rollover implication.
- **A failing source must not stop the router.** HaGeZi's "Multi" list in hosts form was returning
  HTTP 403 from jsDelivr ("Package size exceeded the configured limit of 150 MB") while the Pi-hole kept
  serving a stale cached copy. The updater of this repository keeps the last good copy of every source
  and refuses a build whose size changes too much.

## What was not established

- Why the knee is where it is (cache effects are a hypothesis).
- Whether Leonid Evdokimov's patch series, announced on dnsmasq-discuss in 2024 and not merged as far as
  the public archive shows, removes this scan: the series was described in a mail without a repository
  link and the patches were not read.
- Whether the scan has been reported before.
- The behaviour of the blocker with a list in the 1.6 million entry range: extrapolation from the
  per-entry memory figure gives about 80 MB; not run.
- Any figure for listed (blocked) names; the scripts measure them but they are not part of the argument.
