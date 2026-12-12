# 0004. Unbound 1.6.0 from Debian stretch packages

**Superseded on 2026-12-12 by [0009](0009-static-unbound.md)** (a current Unbound, built static). Kept as the
record of what v0.1.0 and v0.1.1 ship.

**Context.** EdgeOS 3.0.1 is Debian 9 (stretch), 32-bit big-endian MIPS. Debian dropped big-endian MIPS
after buster; stretch's `unbound` 1.6.0-3+deb9u2 (2018) is the newest package for this userland.

**Decision.** Use the stretch `.deb` files from `archive.debian.org`, hash-pinned (hashes taken from the
signed stretch index), extracted under `/config/user-data`, run with `LD_LIBRARY_PATH`. The root trust
anchor is pinned inline (KSK-2024 DS). The daemon runs as `nobody` (0006).

**Consequences.** No build step; 12 MB resident; validates DNSSEC. But: no security updates since 2018, and
Unbound 1.6.0 predates fixes for issues that **answers from the Internet** can trigger (KeyTrap and NSEC3
CPU exhaustion in 2024, cache-poisoning hardening up to 2025). Listening on loopback only limits who asks,
not who answers: any web page a household member opens can make the resolver fetch an attacker's zone. The
realistic worst case is the router's CPU pinned by a crafted zone; running as `nobody` limits what code
execution could do. No automatic root-key tracking.

**Reopen if.** A practical exploit appears, the root key rolls, or the effort becomes cheap: the
cross-toolchain and the reproducible static build now exist for dnsmasq ([building.md](../guide/building.md)),
so a static, current Unbound (with OpenSSL and expat built in) is a bounded job. It is the natural next step.
