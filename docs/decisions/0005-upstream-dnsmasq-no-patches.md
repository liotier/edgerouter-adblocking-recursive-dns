# 0005. Build the blocker from a signed upstream commit, no local patches

**Supersedes** the "patched dnsmasq 2.91" build of 2026-12-10 (binary `dnsmasq-blocker-2.91r3-mips-static`).

**Context.** Stock dnsmasq up to 2.93 costs 6.7 ms per unlisted query with 1.2 million names on the ER-6P
(a linear scan in `lookup_domain()`). This project wrote a fix on 2026-12-10, then found on 2026-12-11 that
upstream had applied an equivalent fix (9e457b1) on 2026-11-29. Upstream master also carries post-2.93
security fixes.

**Decision.** Build unmodified upstream at a pinned commit (`build/dnsmasq/UPSTREAM`), verified against
Simon Kelley's signing key, statically, reproducibly; ship the exact source next to the binary.

**Consequences.** No patch to carry or rebase; upstream's security fixes included; a reproducible binary
that CI can rebuild and compare. The binary is unreleased upstream code (master between 2.93 and 2.94):
move the pin to the 2.94 release when it exists. The x86 comparison showed identical replies and identical
CPU to our patch; the router benchmark (runbook step A5, 2026-12-11) gave 160 to 230 µs per unlisted query at
every list size, as predicted ([findings section 8](../findings/findings.md)). In production since 2026-12-12.
(Updated 2026-12-16: this said the router benchmark was pending.)
