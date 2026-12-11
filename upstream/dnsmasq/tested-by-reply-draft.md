# Draft: "Tested-by" reply for 9e457b1 (not sent)

Status: **incomplete on purpose**. Fill the router figures from `bench/dm-knee-test.sh` run with the
2.93-62-g8c43e4d build, then decide whether to send. Send from your own address, as a reply to
[2026q4/018657](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018657.html) (Simon's
"Patch applied") so that it threads, to dnsmasq-discuss@lists.thekelleys.org.uk (subscribers only:
https://lists.thekelleys.org.uk/mailman/listinfo/dnsmasq-discuss). Plain text, no attachment.

---

```
Subject: Re: [PATCH] Use binary search to find next shorter domain length in lookup_domain()

Another data point for 9e457b1, from a different architecture: a Ubiquiti
EdgeRouter 6P (Cavium Octeon III, 4 in-order MIPS64 cores at 1 GHz,
32-bit big-endian userland), 1.2 million local=/domain/ lines built from
public blocklists, dnsmasq statically cross-built.

Daemon CPU per query for a name that is not on the list (user + system
from /proc/PID/stat over 1,000 queries, cache too small to help):

  entries     2.85 (stock EdgeOS)    master 8c43e4d
    1,000        170 us                <FILL> us
  400,000        470 us                <FILL> us
  600,000      2,150 us                <FILL> us
1,000,000      4,730 us                <FILL> us
1,204,481      6,710 us                <FILL> us

Before the fix, the walk visited tens of thousands of array entries per
query (34,521 for www.google.com, 119,903 for api.openstreetmap.org on
this list); on an in-order core that is about 150 ns per entry. We had
reached the same diagnosis independently and only found this thread
afterwards; our table-based variant measured the same as master on x86,
and identical replies on 25,000 queries, so there is nothing to add but
the numbers.

Thanks,
<NAME>
```

---

Checklist before sending: the `<FILL>` cells come from one run of `bench/dm-knee-test.sh` with the binary of
`localdns/dist/`; the 2.85 column is from [docs/findings/findings.md](../../docs/findings/findings.md),
section 1; the scan counts from the same file, section 2. Nothing about the household or the network.
