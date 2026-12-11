# Draft: "Tested-by" reply for 9e457b1 (not sent)

Status: **complete, not sent; checked against the latest results on 2026-12-11** (after the third acceptance
run). Figures from one run of `bench/dm-knee-test.sh` on the router on 2026-12-11 (both columns from the same
list, back to back; [findings section 8](../../docs/findings/findings.md)).
Whether to send it is the owner's decision. Send from your own address, as a reply to
[2026q4/018657](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018657.html) (Simon's
"Patch applied") so that it threads, to dnsmasq-discuss@lists.thekelleys.org.uk (subscribers only:
https://lists.thekelleys.org.uk/mailman/listinfo/dnsmasq-discuss). Plain text, no attachment.

---

```
Subject: Re: [PATCH] Use binary search to find next shorter domain length in lookup_domain()

Another data point for 9e457b1, from a different architecture: a
Ubiquiti EdgeRouter 6P (Cavium Octeon III, 4 MIPS64 cores at 1 GHz,
32-bit big-endian userland), with 1.17 million local=/domain/ lines
built from public blocklists, dnsmasq statically cross-built from
8c43e4d.

Daemon CPU per query for a name that is not on the list (user + system
from /proc/PID/stat over 1,000 queries, cache too small to help; both
builds on the same list, back to back, the first N lines for each size):

    entries   2.85 (stock EdgeOS)   master 8c43e4d
      1,000          180 us              160 us
    200,000        1,110 us              200 us
    400,000        1,940 us              210 us
    600,000        3,380 us              220 us
    800,000        4,630 us              220 us
  1,000,000        5,750 us              220 us
  1,174,320        6,690 us              230 us

Memory is unchanged at about 50 bytes per entry (58.6 MB peak at full
size). The build runs on the router as a separate blocking instance
under systemd, and gives the expected answers there: NXDOMAIN for listed
names and for a subdomain of one, normal answers for other names.

Before the fix, instrumented on a similar list, the walk visited 8,600
to 120,000 entries per query for the ordinary names we tried, which
implies about 150 ns per entry on this router.

We had reached the same diagnosis independently and only found this
thread afterwards. Our own fix precomputed, for each entry, the index of
the next shorter one: one read per missed suffix where the binary search
takes about 15. A CPU on which each entry of the old walk cost 150 ns is
where that difference could show, and it does not: on the router our fix
measured 160 to 200 us per query at every size (on that similar list),
master 160 to 230 us, against 160 to 180 us for the stock build with
only 1,000 entries. The gap is at most three ticks of the 10 ms clock
over 1,000 queries, between different lists and days. On x86 both
measured the same and gave identical replies on 25,000 queries. As the
table also costs 4 bytes per entry (4.7 MB here), we are not proposing
it.

Thanks,
<NAME>
```

---

Checklist before sending: put your name in place of `<NAME>`; if your mail client does not reply from the
archive's link, add the header `In-Reply-To: <614d044c-8930-4b85-b39c-3475e72fef14@thekelleys.org.uk>` (Simon's
message, as the archive's reply link gives it) so that the reply threads; the figures are those of
[findings section 8](../../docs/findings/findings.md) (router, 2026-12-11); the scan counts are the range of the ordinary
names in section 2's table (the earlier list, hence "a similar list"; `x.co` and `nodots` left out as not ordinary); the figures for our own fix are those of section 1 (router, 2026-12-10, the earlier
list); the expected answers are those of the self-test in the third
acceptance run ([journal 05](../../docs/journal/05-first-router-install.md)). Nothing about the household or
the network. Not claimed, because unverified: that the Octeon III core is in-order (an earlier version of this
draft said so).
