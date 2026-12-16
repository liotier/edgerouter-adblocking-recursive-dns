# Upstream projects: what we changed, what we sent, what we follow

This project runs third-party software on a router. Every change to that software belongs upstream, or it
is a maintenance debt. This file is the ledger.

**Policy.** No long-lived fork. A local change lives as a patch file next to the build that applies it
(`build/<project>/patches/`), against a pinned upstream commit, with a reason and a plan to send it
upstream. When upstream takes the change, or makes it unnecessary, the patch moves to an `archive/`
directory with the evidence. A GitHub fork of dnsmasq would add a mirror to maintain and nothing to show:
upstream has no GitHub presence, takes patches by mail (`git format-patch` / `git send-email` to
dnsmasq-discuss), and its git is public at `https://thekelleys.org.uk/git/dnsmasq.git`
(`git://` is often firewalled). Decision record: [docs/decisions/0008-no-fork.md](../docs/decisions/0008-no-fork.md).

## Ledger

| Upstream | Item | Status (dated) | Where |
|---|---|---|---|
| dnsmasq | Linear scan in `lookup_domain()` costing 6.7 ms per query at 1.2 M `local=` entries on the ER-6P | **Fixed upstream** by 9e457b1 (sppmasterspp, 2026-11-28, committed by Simon Kelley on 2026-11-29, announced 2026-11-30), before our patch was sent. Our patch is archived, not sent. | [dnsmasq/README.md](dnsmasq/README.md) |
| dnsmasq | Static glibc build aborts in `getpwnam()` under `passwd: compat` | **Not an upstream bug**: `--user= --group=` (both empty) skips every lookup; privileges are dropped by systemd instead. Local patch retired. | [dnsmasq/README.md](dnsmasq/README.md) |
| dnsmasq | `--blocklist` (hashing + Bloom filter, 8 bytes per name; CNAME-target blocking), Roman Valls Guimera, [2026q4/018579](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018579.html), v2 in 018659 | **Following.** Not merged as of 2026-12-11. Would cut the blocker's memory by about 6x and close the CNAME-cloaking gap (see [docs/BACKLOG.md](../docs/BACKLOG.md)). | - |
| dnsmasq | A "Tested-by" with Octeon numbers for 9e457b1 | **Sent** by the owner on 2026-12-11: [2026q4/018676](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018676.html) | [dnsmasq/tested-by-reply.md](dnsmasq/tested-by-reply.md) |
| dnsmasq | `--strict-order` drops the SERVFAIL or REFUSED of the last server: the client gets no reply (the blocker has never returned SERVFAIL) | **Sent** by the owner on 2026-12-12: [2026q4/018677](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018677.html). Not in the archive 2021q1 to 2026q4 before. No reply in the archive as of 2026-12-15. | [dnsmasq/strict-order-servfail/](dnsmasq/strict-order-servfail/report.md) |
| Unbound | none | The router runs Debian stretch's 1.6.0 (2018), unmodified. The next kit builds 1.26.3 from the signed release tarball, unmodified (2026-12-12). | [docs/decisions/0004-unbound-stretch-packages.md](../docs/decisions/0004-unbound-stretch-packages.md) |
| EdgeOS (Ubiquiti) | Observations only (closed source): `hwnat` is MediaTek-only, `options` lines in `service dns forwarding`, `dhcp6c` DUID format | Documented, nothing to send | [docs/guide/](../docs/guide/) |
