> **SUPERSEDED, DO NOT SEND.** Upstream fixed this scan in commit 9e457b1 (2026-11-28) before this draft
> was written. Kept as a record. See [../../README.md](../../README.md).

# Draft post for dnsmasq-discuss

Status: draft for the repository owner to review and send **from their own address**. Nothing has been sent.
The list accepts posts from subscribers only
(subscribe at https://lists.thekelleys.org.uk/mailman/listinfo/dnsmasq-discuss, post to
dnsmasq-discuss@lists.thekelleys.org.uk). Fill in the placeholders in angle brackets. The numbers are
those of [findings.md](../../../../docs/findings/findings.md); the method is in [methodology.md](../../../../docs/findings/methodology.md).

## Before sending

1. Subscribe, and read the replies to Leonid Evdokimov's mails again: if his series has been merged or
   answered since this draft was written (December 2026), adapt the second question.
2. Check the current master, not only 2.93: `git clone git://thekelleys.org.uk/dnsmasq.git`, then look at
   the `while (++try != daemon->serverarraysz)` loop in `lookup_domain()` (`src/domain-match.c`). The loop
   was identical in the 2.85, 2.91, 2.92 and 2.93 sources; master was not checked.
3. The patch in `upstream/0001-Avoid-a-linear-scan-in-lookup_domain.patch` is a `git format-patch` file against 2.93 with a
   placeholder author (`Your Name <you@example.invalid>`) and **no `Signed-off-by`**. Apply it on a master
   checkout (`git am`), fix the author (`git commit --amend --reset-author --signoff`), then either attach
   `git format-patch -1` output or send with `git send-email` (the usual route on this list, see
   https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2023q2/017103.html). dnsmasq is GPL v2 or v3
   (https://www.thekelleys.org.uk/dnsmasq/doc.html): the patch carries that licence.
4. Put the repository URL in place of `<REPO-URL>`.

## Message

Subject: lookup_domain(): linear scan per query with very large local=/server= lists (measurements on a MIPS router, patch attached)

```
Hello,

This follows Leonid Evdokimov's mails "dnsmasq + huge number of domains
or hosts" [1] (July 2024), where he asked for real-world test cases of
25,000 domains and more, and "About resolution performance and adblock"
[3] (November 2024), which received no replies with test cases. I have
one, and a small patch for what it shows. I have not read Leonid's
patch series (see question 2).

Setup. A router-local ad blocker: dnsmasq 2.85 (stock EdgeOS build) and
2.91 (release tarball, static build), no DHCP, forwarding to a local
Unbound, with 1,172,282 local=/domain/ lines (the union of five public
blocklists, names covered by a listed parent removed). Hardware: Ubiquiti
EdgeRouter 6P, Cavium Octeon III, 4 cores at 1 GHz, 973 MB RAM.

Observation. The CPU time of dnsmasq per query for a name that is NOT on
the list, 1,000 queries per size, user + system from /proc/PID/stat:

    entries      stock 2.85
      1,000      170 us
    200,000      190 us
    400,000      470 us
    600,000    2,150 us
    800,000    3,550 us
  1,000,000    4,730 us
  1,204,481    6,710 us   (6,520 us of it user time, no page faults)

Memory is not the problem: about 50 bytes per entry, 62.6 MB peak RSS at
1.2 million entries. Load time is about 10 s.

Cause. The cost is not the binary search (26 to 83 comparisons per query
with this list, counted with a few fprintf's). It is the loop in
lookup_domain() that runs when the binary search fails at one suffix
length:

    while (++try != daemon->serverarraysz)
      if (old != (len = daemon->serverarray[try]->domain_len))
        { crop_query = qlen - len; break; }

It walks every following entry of the same domain_len to find the next
shorter length. With this list the walk covers, per query: x.co 5
entries, google.com 30,641, www.google.com 34,521, cdn.jsdelivr.net
106,760, api.openstreetmap.org 119,903. Each entry is a separate heap
object behind a pointer array, so on an in-order 1 GHz core the walk is
memory-latency bound (about 150 ns per entry implied on the router, 3 ns
on an x86 VM). The loop is the same in 2.85, 2.91, 2.92 and 2.93. The 2.86
announcement says lookup time grows with the logarithm of the number of
domains [2]; that holds for the binary search but not for this walk. With
a wildcard domain configured (the code then steps one character at a
time instead of one label) the cost is about ten times worse in my x86
test.

Patch (attached, 40 lines, only src/domain-match.c). After the array is
sorted in build_server_array(), fill next_diff[i] with the index of the
first entry after i whose domain_len differs from entry i's (4 bytes per
entry), and use it in lookup_domain() instead of the walk. The old loop
stays as a fallback if the table could not be allocated.

Result on the router, same list: 200 us per unlisted query at every
size from 1,000 to 1.2 million entries (the floor is the cost of the UDP
exchange), 33 times lower than stock at 1.2 million; peak RSS 60.1 MB
(the 4.7 MB table does not show in the peak).

Equivalence. I compared complete replies of an unpatched and a patched
build for about 25,000 queries on a 1.17 million entry list: listed
names, their subdomains and parents, random two-label and deep names,
names of every length from 1 to 119, popular names; and A and AAAA
queries for names around address=, a wildcard local=/*d/, nested
server=/local=, short domains and a "lan" rule. No difference (rebased
on 2.93 for this message; also done on 2.91 and, for the MIPS static
build, under qemu-user). Not covered: --address=/#/, DNSSEC-validating
configurations.

Questions.
1. Is the walk known, and is there a reason for it that I have missed
   (for instance an invariant that makes next_diff stale after the array
   is modified without build_server_array() being called)? In 2.93 the
   array is written only in build_server_array(), domain_len is set
   only in add_update_server(), and as far as I can tell every path that
   adds or changes servers (option parsing, resolv-file reload, DBus)
   is followed by check_servers(), which ends in build_server_array();
   forward.c only reads the array.
2. Leonid, does your series (the hash table plus binary search, "20x
   faster lookup" [4]) remove this walk? If it does, my patch is moot and
   I would rather test your branch on this list and report. Your
   mail names no repository; could you point me to one?
3. If the patch is welcome as it is, I will resend it in whatever form
   you prefer (the list archive says git send-email).

Everything needed to reproduce the numbers is public: the patch, an
instrumentation patch that prints the counts above, the benchmark and
equivalence scripts, and the notes on method: <REPO-URL>. The blocklist
itself is built from public lists by the scripts there; the 1.2 million
name list used for the router runs is a Pi-hole export and is not
published, but any list of that size built by the updater behaves the
same way.

Thanks,
<NAME>

[1] https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2024q3/017627.html
[2] https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2021q3/015555.html
[3] https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2024q4/017831.html
[4] https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2024q4/017780.html
```

## Notes for the sender

- **Why the post asks rather than asserts.** The public archive shows Leonid Evdokimov describing a series
  (in October 2024: struct padding, string interning, an inlined qsort, a hash table with binary search,
  a cache-aware binary search, an mmap-able trie) and asking for a merge or an explicit decline; a list
  member asked Simon Kelley in the same month to judge pending patches
  (https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2024q4/017794.html). No reply from the
  maintainer is visible in the threads read. Whether that series removes the walk is unknown: the mail
  gives no repository and the patches were not read. A post that claims otherwise would be wrong.
- **Earlier context worth knowing.** In a 2021 thread ("Partial denial of service with dnsmasq on resource
  constrained systems",
  https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2021q2/014994.html) the maintainer said the
  code never envisaged such list sizes. Simon Kelley has asked in the past to be sent patches
  (https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2015q2/009518.html).
- **Possible second post** (separate thread, only if wanted): the `strict-order` behaviour of 2.85 on
  SERVFAIL for exchanges without EDNS, and the "no reply at all after the last server fails" case. See
  section 6 of [findings.md](../../../../docs/findings/findings.md). It was observed on 2.85 only; newer versions were not tested.
- **Tone.** One topic per post, numbers first, the patch small, and an exit for the maintainer
  ("if it is moot, say so"). Do not mention the household, the router's ISP or any name from the list.
