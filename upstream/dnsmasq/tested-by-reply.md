# "Tested-by" reply for 9e457b1 (sent 2026-12-11)

Sent by the owner to dnsmasq-discuss on 2026-12-11, in the thread of the patch:

- [2026q4/018676](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018676.html), 17:35 UTC,
  plain text, opening with the line "(Sorry for HTML body in previous - my first post here. Proper plain text
  follows)";
- [2026q4/018675](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018675.html), 17:31 UTC,
  the same text, sent first with an HTML body.

The text below is the message as composed, taken from the HTML part of 018675, which kept its layout. Sources
of the figures: [findings section 8](../../docs/findings/findings.md) (the table, memory), section 1 (our own fix
on the router), section 2 (the scan counts); the expected answers are those of the self-test in the third
acceptance run ([journal 05](../../docs/journal/05-first-router-install.md)). Against the last draft, the sent
text says "an Ubiquiti", adds the closing and the signature, and lacks the final "it." of the last paragraph
(lost in copying).

**Why the archive shows the text without its line breaks** (measured from the two archived messages; the
mechanism inside Thunderbird is inferred). The text was pasted from GitHub's rendered page, as an HTML code
block (`<pre class="notranslate"><code>`). In the HTML part of 018675 every line break and the table are
intact. The plain-text versions of both messages, which Thunderbird generated from that HTML, are identical:
the lines are joined and rewrapped, each line ends with a space (format=flowed soft breaks,
[RFC 3676](https://www.rfc-editor.org/rfc/rfc3676)), and a `|` stands exactly where each `<code>` tag opened
or closed. The list keeps line breaks in other messages (the quoted lines of 018657, for example). So the
layout was lost in the conversion at the sender, not by the list. Next time: copy from the file's "Raw" view
on GitHub, not from the rendered page, and start the message in plain text (hold Shift while clicking Write
or Reply, or turn off "Compose messages in HTML format" in the account's Composition settings) before pasting.

---

```
Subject: Re: [PATCH] Use binary search to find next shorter domain length in lookup_domain()

Another data point for 9e457b1, from a different architecture: an Ubiquiti
EdgeRouter 6P (Cavium Octeon III, 4 MIPS64 cores at 1 GHz, 32-bit
big-endian userland), with 1.17 million local=/domain/ lines built from
public blocklists, dnsmasq statically cross-built from 8c43e4d.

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

Memory is unchanged at about 50 bytes per entry (58.6 MB peak at full size).
The build runs on the router as a separate blocking instance under systemd,
and gives the expected answers there: NXDOMAIN for listed names and for a
subdomain of one, normal answers for other names.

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

Thanks !
Jean-Marc Liotier
```
