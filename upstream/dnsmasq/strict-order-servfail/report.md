# Report: `--strict-order` drops the last server's SERVFAIL

**Status: sent by the owner on 2026-12-12 at 14:26 UTC, plain text, with `repro.py` attached:
[2026q4/018677](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018677.html).** The text is the one below, without the signature line. The archive moved the
attachment out of the message ("A non-text attachment was scrubbed") and links it as a separate file,
[attachment.py](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/attachments/20261212/a8da77b1/attachment.py), byte-identical to [`repro.py`](repro.py) (same 2,067 bytes and SHA-256, checked
2026-12-12). No answer yet.

**What it reports.** With `--strict-order`, when the last upstream server answers SERVFAIL or REFUSED,
dnsmasq sends the client nothing. Found on the router: the blocker (upstream master `8c43e4d`, run with
`strict-order`) has never returned SERVFAIL.

**Evidence.**
- Sandbox (2026-12-12): [`repro.py`](repro.py) against a native x86-64 build of `8c43e4d`: `(default) rcode 2
  after 1 ms`, `--strict-order no reply within 3 s`. The blocker's MIPS build under qemu, with its own options
  and fake upstreams: the same for one or two servers, with or without EDNS, and for REFUSED.
- Router (2026-12-12): `drill` to the blocker for a DNSSEC-bogus name got no reply in three tries (15 s); a
  LAN client's `dig` through the front end took 5.0 s (its timeout, then a retry that bypassed the blocker).
- Write-ups: [findings section 6](../../../docs/findings/findings.md), [journal 06](../../../docs/journal/06-phase-b-and-a-current-unbound.md).

**Not reported before** (checked 2026-12-12). The thread indexes of dnsmasq-discuss from 2021q1 to 2026q4
were searched for subjects with "strict", "SERVFAIL", "retry" or "no reply", and the matching threads read.
Closest:
- [2023q1/016877](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2023q1/016877.html), "Query on
  strict-order": servers that do not respond; Simon Kelley explains that later servers are reached on client
  retries and calls `strict-order` "generally a bad idea" ([016887](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2023q1/016887.html)).
- [2024q3/017642](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2024q3/017642.html), "strict-order
  and EDNS0": SERVFAIL not retried when the query carries EDNS options (the `FREC_HAS_EXTRADATA` condition,
  which master no longer has). No reply in the archive.
- [2026q4/018658](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018658.html), Ryan Shea,
  2026-12-02: a second client's duplicate query advances to the next server (same `old_src`/`old_reply`
  logic). A different defect. No reply in the archive as of 2026-12-12.

**Expect the answer "do not use strict-order".** The message says why this setup needs it: public fallbacks
that must not see ordinary traffic.

**How it was to be sent.** Plain text (hold Shift when clicking Write, or turn off HTML composition), text copied from
the file's **Raw** view on GitHub, not the rendered page ([tested-by-reply.md](../tested-by-reply.md) says what
went wrong last time). Attach `repro.py`, or paste it after the message. Fill in the signature.

---

```
Subject: --strict-order: SERVFAIL or REFUSED from the last server is dropped, the client gets no reply

With --strict-order, when the last upstream server in the list answers
SERVFAIL (or REFUSED), dnsmasq sends nothing back to the client, which
waits for its own timeout. Without --strict-order the SERVFAIL is relayed
at once. Seen with master (8c43e4d), on x86-64 and on MIPS, with one
server or several, with and without EDNS in the client's query.

Reproduction: the attached repro.py (Python 3 only) starts a fake
upstream that answers every query with SERVFAIL, runs dnsmasq with that
single server, and sends one query:

  (default)        rcode 2 after 1 ms
  --strict-order   no reply within 3 s

REFUSED behaves the same. With two servers that both answer SERVFAIL, the
query goes to both and the client still gets nothing. A SERVFAIL followed
by a server that answers works as intended: the answer comes back.

As far as I can read src/forward.c at 8c43e4d:

- reply_query(), lines 1276-1283: on SERVFAIL or REFUSED with
  forwardall == 0, the saved query is restored into the buffer and passed
  to forward_query(-1, NULL, ...), that is, with no client socket;
- forward_query() sets old_reply because a frec is passed (line 201);
  under --strict-order, with no later server, it jumps to reply
  (lines 494-512);
- the reply block sends only if (udpfd != -1) (line 590), which is false
  on this path, then frees the frec. The SERVFAIL itself was overwritten
  by the restored query.

The give-up branch dates from 2561f9f ("Fix confusion in DNS retries and
--strict-order", 2021-09-27).

What I would expect: the last server's SERVFAIL or REFUSED relayed to the
client, as without --strict-order; for instance by not re-sending from
reply_query() when --strict-order leaves no later server to try.

Why strict-order here: a dnsmasq that blocks about a million names with
local=/name/ sits in front of a local validating resolver, with public
resolvers listed after it as a last resort only. They must not see
ordinary traffic, which is what --strict-order gives. A validating
resolver answers SERVFAIL for every DNSSEC-bogus name, so each such name
now costs the client a full timeout (5 s for dig) instead of an immediate
SERVFAIL; on the router where we found it, drill against this dnsmasq got
no reply to any of its three tries. The same happens with no fallback
configured at all, as soon as --strict-order is set.

Possibly related, but different: Ryan Shea's report of 2 December
(018658) on the old_src logic, and Karel Bilek's question of July 2024
(017642) on SERVFAIL and EDNS options.

I can try to propose a patch if that would help.

[signature]
```
