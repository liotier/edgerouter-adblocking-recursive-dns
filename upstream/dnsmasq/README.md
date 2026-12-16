# dnsmasq

## Where the blocker's dnsmasq comes from

Unmodified upstream, built from a **signed upstream commit** pinned in
[`build/dnsmasq/UPSTREAM`](../../build/dnsmasq/UPSTREAM) (today `8c43e4da4c92`, "v2.93-62-g8c43e4d",
2026-12-06), by [`build/dnsmasq/build-static.sh`](../../build/dnsmasq/build-static.sh). Every upstream commit
is signed with Simon Kelley's key `D6EA CBD6 EE46 B834 248D 1112 15CD DA6A E191 35A2`; release tags are not
signed, so a pinned commit is also the most verifiable thing to build from.

Why a commit and not the 2.93 release:

- 9e457b1 (the `lookup_domain()` fix, below) is not in any release yet;
- the post-2.93 commits include a dozen security fixes the router's stock 2.85 and our earlier 2.91 build
  lack: `5ef5406` possible DNSSEC bypass in `prove_non_existence_nsec()`, `145abca` DNS name buffer
  overflow, `738c049` OOB heap write in `blockdata_read()`, `035eaa2`/`1f203d2` OOB reads in `find_soa()`,
  `c936b17` OOB read in `edns0.c`, `cc32bce` SAD DNS mitigation (connected UDP sockets), and others
  (`git log v2.93..8c43e4d`).

Move the pin to the 2.94 tag's commit when it is released, rebuild, rerun `bench/dm-knee-test.sh` on the router.

## 1. The `lookup_domain()` scan: found here, fixed upstream first

**What we found (2026-12-10).** With a million `local=/domain/` lines, stock dnsmasq on the ER-6P spent
6.7 ms of CPU per query for an unlisted name, against 0.17 ms with a thousand lines. Instrumentation showed
why: after a failed binary search at one suffix length, `lookup_domain()` walked every following array entry
of the same length to find the next shorter length (tens of thousands of entries per query). We wrote a
40-line fix (a precomputed "next index with a different length" table), measured 0.2 ms flat on the
router, verified identical replies, and prepared a post for dnsmasq-discuss.
Evidence: [docs/findings/findings.md](../../docs/findings/findings.md), sections 1 to 4.

**What we had missed.** The same scan had been reported and fixed **twelve days earlier**:
[2026q4/018649](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018649.html) (sppmasterspp,
2026-11-28, ARMv8 router, 413k entries, binary search for the next shorter length bucket, verified on
503,402 differential cases), committed by Simon Kelley on 2026-11-29 and announced on 2026-11-30
([018657](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018657.html): "Patch applied, it
works nicely for me, and is a very sensible thing to do"). Commit 9e457b1, with an OpenWrt context:
[openwrt/openwrt#27007](https://github.com/openwrt/openwrt/issues/27007). We had checked the 2.92 and 2.93
**release tarballs** and concluded "the loop is unchanged in 2.93, the current release". True, and beside the
point: the fix was in master. Lesson recorded in [docs/journal/lessons.md](../../docs/journal/lessons.md).

**Comparison (sandbox, x86-64, 2026-12-11)** with `build/dnsmasq/tests/equiv_test.py`, on the real
1,174,077-entry list built by our updater plus `extra.conf` (address=, wildcard, nested server=/local=):

| Pair | Replies (25,523 queries, rcodes; 120 whole replies) | CPU per unlisted query |
|---|---|---|
| 2.93 vs master (8c43e4d) | 0 differences | 2,097 µs vs 57 µs |
| our 2.91 + next-diff table vs master | 0 differences | 43 µs vs 43 µs |

Upstream's binary search costs about 15 extra comparisons per miss where our table cost one read; on x86
the difference is below the measurement's resolution. On the router it is expected to be negligible too
(about 15 scattered reads against tens of thousands before), but that was a prediction, to be checked with
`bench/dm-knee-test.sh` before wiring (runbook phase A). Checked on 2026-12-11: 160 to 230 µs per unlisted query
at every list size ([findings section 8](../../docs/findings/findings.md)).

Archived material (patch in two forms, the write-up, the unsent post, the old build script, the
instrumentation patch): [archive/2026-12-lookup-domain-next-diff/](archive/2026-12-lookup-domain-next-diff/).

## 2. Static glibc and `getpwnam()`: replaced by configuration

A static glibc cannot load the router's NSS modules (`passwd: compat`), so dnsmasq's privilege drop
(`getpwnam("nobody")`, `getgrnam("dip")`) failed: first an assertion on the router, then our "numeric ids"
patch. Reading `src/dnsmasq.c` and `src/option.c` gives a simpler answer: `opt_string_alloc()` returns NULL
for an empty argument, so `--user= --group=` leaves `daemon->username` NULL and sets `group_set`, and
dnsmasq makes no NSS call at all. The process is started unprivileged by systemd (`User=nobody`), which is
dynamically linked and uses the router's NSS normally.

Checked 2026-12-11 under qemu-user with an `nsswitch.conf` of `passwd: compat` (the router's): the default
user fails ("unknown user or group: nobody"); with `--user= --group=` as uid 65534 the binary opens only its
configuration file, `/dev/null`, `/dev/urandom` and `/proc/self/fd`, and answers. No patch, nothing to send
(the behaviour is a documented consequence of the options; at most a man-page sentence, not worth a thread).

## 3. Following: `--blocklist` (Roman Valls Guimera)

[2026q4/018579](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018579.html) (v1, 2026-10-10)
and 018659 (v2): a `--blocklist=<file>` option storing 64-bit keyed hashes (8 bytes per name, against about
50 for a `local=` entry), an optional Bloom filter, and a third patch that also blocks **answers that reach a
listed name through a CNAME**. Not merged at the time of writing; no reply from Simon Kelley in the thread
index. Relevance here: memory (60 MB to about 10 MB for our list), load time, and CNAME cloaking, which the
current blocker does not catch and Pi-hole did ([docs/BACKLOG.md](../../docs/BACKLOG.md)). Test it on the router
if it is merged.

## 4. Our numbers, reported

Simon has applied 9e457b1; nothing was needed from us. A short "Tested-by" with big-endian MIPS figures (a
1 GHz Octeon III core, three times the list size of the original report) adds data for router users,
OpenWrt's in particular. **Sent by the owner on 2026-12-11:** [2026q4/018676](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018676.html) (160 to 230 µs per query
for master at every size, 6,690 µs for 2.85 at 1,174,320 entries; no measurable cost of the binary search
against our table on the router). The text as sent, and why the archive shows it without line breaks:
[tested-by-reply.md](tested-by-reply.md).
