# 0009. A current Unbound, built static from pinned release tarballs

**Context.** Up to v0.1.1 the kit ran Debian stretch's Unbound 1.6.0 (decision [0004](0004-unbound-stretch-packages.md)):
no build step, but code from 2016 with Debian's patches up to 2018, in the data path of every DNS answer the
household receives. Unbound 1.26.1 to 1.26.3 alone (2026) fixed a heap overflow in DNSSEC canonicalisation,
algorithmic-complexity attacks on validation and two remote code execution paths (in DNS over QUIC, which
the kit does not build), among others ([download page](https://nlnetlabs.nl/projects/unbound/download/),
read 2026-12-12). The blocker had shown that a static, reproducible cross-build for the router works.

**Decision.** Build Unbound 1.26.3, with OpenSSL 3.5 (LTS) and expat built in and ldns's `drill`, statically
with the blocker's toolchain, from release tarballs pinned by SHA-256 after checking their signatures
([`build/unbound/`](../../build/unbound/), [building.md](../guide/building.md#unbound)). Ship it as one
tarball in the release; the installer unpacks it under `unbound/<name>/` and points `unbound/current` at it.
Unbound's built-in event loop, one thread. Same unit, same configuration otherwise, still as `nobody`.

**Consequences.** Current code with a known update path: bump the pins in `UPSTREAM`, rebuild, test, release.
No dependency on `archive.debian.org` at install time. About 19 MB on `/config` instead of the packages'
extracted tree. The project now follows two upstreams' security releases, and OpenSSL's (3.5 is supported
until 2030-04-08). GOST (algorithm 12) is not built. The root anchor stays pinned for now; RFC 5011
tracking is possible with this Unbound but needs a file it can write (backlog item 10).

**Tested.** The same SHA-256 in the sandbox, with and without flex installed, and in CI (once the parser
fix was in: journal 06); under qemu, as `nobody`, with the router's NSS
configuration and no library: the configuration check, the unit's commands, an answer from the local
zone, an upgrade over a v0.1.x layout. **Not yet tested on the router**, and not yet released.

**Reopen if.** The router shows a problem the emulation did not (memory, the event loop under real load), or
a musl build (backlog item 15) becomes the blocker's toolchain: Unbound would follow.
