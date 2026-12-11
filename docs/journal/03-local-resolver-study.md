# 03. Resolver and blocker on the router (2026-12-10)

**Goal, as the owner put it.** No dependency on a server other than the router; censorship pressure on public
resolvers argues for recursion; blocklists stay an external dependency, but a failed update must not deny
service.

**Candidates.** Technitium DNS (suggested by the owner): a .NET application, and .NET has no MIPS target: out.
Pi-hole FTL: no MIPS build. AdGuard Home: has a MIPS build and an article shows it on an ER-6P, without
figures; not evaluated (the assistant's download was refused by a safety check in its sandbox and not
retried). Knot Resolver: needs a little-endian build and Python 3.9 for its manager. OpenWrt: excluded by the
owner. What remained: Unbound for recursion, dnsmasq for the list.

**The router, measured.** Debian 9.13 (stretch) userland, glibc 2.24, 32-bit big-endian MIPS on a 64-bit
kernel, systemd 232, BusyBox tools (no `dig`, no `timeout`, a `sha256sum` without `--ignore-missing`), 840 MB
available, no memory cgroup, `nsswitch.conf` in `compat` mode. The assistant had first guessed "buster" from
the apt keys; `/etc/debian_version` said 9.13.

**Unbound from 2018.** Debian dropped big-endian MIPS after buster, so stretch's Unbound 1.6.0 is the newest
package for this userland. The `.deb` files came from `archive.debian.org`, checked against hashes from the
signed index, extracted with `dpkg-deb -x` (no system file touched). One trap: Debian's 1.6.0 enables
`remote-control` by default and refuses to start without its keys. The pilot validated DNSSEC (the AD bit on
signed names, SERVFAIL on a broken zone) in 12 MB, cold lookups 19 to 200 ms. The root key is pinned
(KSK-2024).

**The lists.** A review against the Pi-hole's own hit counts dropped three of eight lists (AdAway: a subset of
another; a "YouTube" list made of video-delivery host names; EasyList's DNS conversion: 32 unique entries).
One more was silently stale: HaGeZi's hosts-format file over jsDelivr returned HTTP 403 ("package size
exceeded the configured limit"), and the Pi-hole had been serving its cached copy without complaint. That
became a design rule for the updater: keep the last good copy per source, say so in the log, and refuse a list
whose size changes implausibly.

**A million names in dnsmasq.** The stock 2.85 loaded 1.2 million `local=` lines in 13 s and 63 MB: memory
was never the problem. CPU was: 6.7 ms per query for a name **not** on the list, against 0.17 ms with a
thousand lines, rising steeply between 400,000 and 600,000 entries. The assistant had predicted about 0.6 ms
by scaling an x86 measurement; it was wrong by a factor of ten.

**A static build, twice wrong.** A static dnsmasq 2.91 built in the sandbox aborted on the router: a static
glibc cannot load the router's NSS modules, and dnsmasq looks up the user `nobody`. The sandbox test had passed
because the sandbox's `nsswitch.conf` said `files`. A patch accepting numeric ids fixed it; the binary then ran,
and was exactly as slow as the stock one. So the cost was not a version problem.

**The scan.** Counters in `lookup_domain()` showed where the time went: after a failed binary search at one
suffix length, a loop walks every following entry of the same length to find the next shorter one, tens of
thousands of entries per query on a real list; on the router's 1 GHz core that is about 150 ns per entry ("in-order" removed on 2026-12-11: unverified, [findings section 2](../findings/findings.md)). A
precomputed "next index with a different length" table removed it: 0.2 ms per query at every list size, 33
times lower, identical replies on 25,000 test queries. The loop was "unchanged in 2.92 and 2.93, the current
release", which the assistant checked in the release tarballs.

**Packaging.** The same day: an installer, systemd units and a timer, the fail-safe updater and its test
suite, a runbook in three reversible phases, and a draft post for dnsmasq-discuss, packaged as a zip for
import into this repository.
