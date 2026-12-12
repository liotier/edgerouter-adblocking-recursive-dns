# 06. Phase B begins; a current Unbound (2026-12-12)

**The plan.** After v0.1.1, the owner listed the remaining goals: an SSH key on the router, the stack wired
into the LAN without the Pi-hole (192.168.1.3), packaging, a current Unbound, then release and the merge into
`main`. The session proposed one change of order, which the owner accepted: build the current Unbound
**before** packaging, because a static Unbound replaces the installer's largest part (assembling stretch's
1.6.0 from `.deb` files), so packaging first would have meant packaging and verifying in production twice.
Order recorded in the backlog.

**A mistake on the way.** The owner fetched the acceptance script from the v0.1.1 tag, as told, and ran
`--fetch-only`: the tag's copy still defaulted to v0.1.0, so it fetched v0.1.0's defective kit (journal 05,
fifth run; nothing was installed). Fixed in the guide and guarded in `release.sh`.

**SSH key.** `ssh-copy-id` failed with "Permission denied" on `.ssh/authorized_keys`: EdgeOS keeps keys in
its configuration and writes that file from it (inferred from the Vyatta lineage; the owner's read-only check
was proposed). The procedure is `loadkey` in configuration mode, `commit`, a test login, then `save`
([proposed change 3](../../République-ER6P-configuration/proposed-changes.md)). Pending on the owner's side.

**Phase B, step B0.** The Pi-hole holds no local DNS records (owner): nothing to move before B2. The
read-only commands of B0 were sent; the open question is whether EdgeOS still writes `no-resolv` once the
three `name-server` entries are removed (if not, the EdgeOS dnsmasq would also forward to the ISP box listed
in `/etc/resolv.conf`, past the blocker).

**A current Unbound.** Upstream first: Unbound 1.26.3 had been released on 2026-12-09 with eleven CVE fixes,
and master had nothing newer than the release notes; OpenSSL 3.5 is the LTS branch (to 2030-04-08). The four
tarballs (Unbound, ldns for `drill`, OpenSSL, expat) were checked against their OpenPGP signatures, and the
signing keys against the projects' pages where they publish them (NLnet Labs' `releases-g2.asc`, the key on
OpenSSL's source page; expat's only through keys.openpgp.org's verified address); the Unbound tarball is also
byte-identical to Debian's `unbound_1.26.3.orig.tar.gz`. Pinned in `build/unbound/UPSTREAM`.

The build needed three corrections, each found by running it:
- ldns's configure reported "OpenSSL ... version 0.9.7 or higher is required": a link failure in disguise.
  OpenSSL 3 uses 64-bit atomics, which 32-bit MIPS gets from GCC's libatomic, and a static link resolves
  left to right while the configure scripts and libtool put `-lcrypto` after anything given in `LIBS`. Fix:
  libatomic's objects go into `libcrypto.a` itself.
- ldns then failed on GOST symbols: its configure assumed GOST without OpenSSL engines. `--disable-gost`
  for both ldns and Unbound (algorithm 12 is deprecated).
- The final report's static check called the host's `readelf`, absent in the release container, where it
  would have passed vacuously. It uses the cross `readelf` and fails if that cannot read the file.

Result: `unbound-1.26.3-mips-static.tar.gz`, SHA-256 `82d9d480...`, the same from two builds in a row.
**CI did not reproduce it** (`6ea2252f...`, `unbound-checkconf` 4 bytes shorter), with the same toolchain
versions. Cause, found by installing flex in the sandbox and getting CI's hash: Unbound's tarball ships its
configuration parser already generated, but its Makefile touches `configparser.h`, which makes
`configlexer.c` look stale, and regenerates it when `flex` is installed, as it is on GitHub's runners. Fix:
`make LEX=: YACC=:`, and the build fails if those files change; with flex installed it gives `82d9d480...`
again. Two builds on one machine prove little about reproducibility: the second host is the test. Under
qemu, as `nobody`, in an emulated root with the router's `compat` NSS configuration and no library:
`unbound-checkconf` passes, the unit's commands start Unbound, it answers from its local zone through the MIPS
`drill`. With the shipped `num-threads: 2`, Unbound warned at start that its built-in event loop cannot handle
more than 1024 descriptors and cut its ports to 477; with one thread it starts clean, so the configuration now
has one thread. Recursion and validation against the Internet could not be tried (the sandbox allows no
outbound DNS: SERVFAIL); that is for the router.

The kit follows: the installer unpacks the tarball under `unbound/<name>/`, points `unbound/current` at it,
restarts Unbound (a plain `start` would have left an upgraded router on the old binary), and removes the
v0.1.x tree only once the new Unbound runs. The qemu test, CI, `release.sh`, the acceptance script and the
guides follow. Decision [0009](../decisions/0009-static-unbound.md) supersedes 0004.

**Order on the router.** The session proposed installing 1.26.3 before B2, so that the phase B soak would run
on the components to be packaged. The owner kept the steps apart: wire the LAN first with the 1.6.0 that
passed acceptance, observe, then change Unbound under real traffic and observe again. Before B2 the stack
carries no LAN traffic, so an Unbound change could only be judged by the self-test, and any difference that
shows only under real queries would surface after B2, mixed with the wiring's effects.
