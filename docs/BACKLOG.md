# Backlog

Ordered by what blocks what. "Router" means the owner runs it; "sandbox" means it can be done from a
repository session. Dates are when the item was written.

**Order agreed with the owner (2026-12-12):** the SSH key (item 5), phase B without the Pi-hole (item 4 and
the runbook), a current static Unbound (item 10), then one `.deb` holding the blocker and Unbound (item 18),
verified on the router, then release, cleanup and the merge into `main`. Unbound comes before the package
because a static Unbound replaces the installer's largest part (assembling stretch's 1.6.0 from `.deb` files):
packaging first would mean packaging and verifying twice.

## Wiring the stack into the router (runbook phases A to C)

1. ~~**Router: benchmark the upstream binary**~~ Done 2026-12-11: 160 to 230 µs per unlisted query at every
   size, 2.85 at 6,690 µs on the same list ([findings section 8](findings/findings.md)). The
   numbers were reported on dnsmasq-discuss on 2026-12-11 ([2026q4/018676](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018676.html); text in
   [tested-by-reply.md](../upstream/dnsmasq/tested-by-reply.md)).
2. ~~**Router: daemons as `nobody`**~~ Done 2026-12-11 (second acceptance run; the first stopped at an Unbound
   configuration defect, [journal 05](journal/05-first-router-install.md)). The self-test passed in the third
   run (DNSSEC validation included), and the first unattended refresh (2026-12-12 04:31, 215 s) passed the
   `--check-only` run. **v0.1.1** published on 2026-12-12 (same binary, corrected kit;
   [RELEASING.md](RELEASING.md) section 4); v0.1.0's kit is defective and is not to be promoted. (2026-12-12)
3. ~~**Router: clock and bootstrap path**~~ Done 2026-12-11. The router's own resolver (`/etc/resolv.conf`) is
   the ISP box, `192.168.0.1`, learned through `eth1`'s DHCP option `name-server update`: NTP at boot and the
   updater's downloads do not depend on the stack, so there is no deadlock. The clock at boot comes from
   `/etc/ubnt/last_time`, written at shutdown and daily at 06:25 (2015-01-01 if missing); Unbound tolerates up
   to 24 h of skew for long-lived signatures ([operations.md](guide/operations.md), "Clock at boot").
   Consequences: phase B must leave the router's own resolver as it is (no `system name-server` pointing at
   the router); keeping the public fallback in `blocker.conf` is now a choice on its own merits (answers
   during an Unbound outage, against queries sent to a public resolver), the owner's. Optional: `date`
   right after the next real reboot. (2026-12-11)
4. **Router: runbook phases B and C** (from B0, how EdgeOS writes the `options` lines, to the reboot test). The Pi-hole (192.168.1.3) holds no
   local DNS records (owner, 2026-12-12): nothing to move to the router before B2. (2026-12-10) Read on
   2026-12-12 (journal 06): the generated `/etc/dnsmasq.conf` has the three `server=` lines, `strict-order`
   and `no-resolv`; `vyatta-dns-forwarding.pl` writes the options after the servers and `no-resolv` last.
   `no-resolv` does not come from the options: the generator writes it only for a `name-server`, `system`,
   `dhcp` or public source, so B2 now adds `options no-resolv`. B0 is complete. B1 decided 2026-12-12: the
   blocker falls back to DNS4EU "Protective with ad blocking" over IPv6, then IPv4, then Cloudflare over IPv6
   (journal 06, with the reasons for that order). B2 and B3 done 2026-12-12 at 14:49: the LAN resolves
   through the stack, the self-test passes through the front end. Soak (B4) passed, read 2026-12-13 and
   2026-12-15 (journal 06): nothing noticed, no restart, the Pi-hole unused. Phase C: the configuration was
   found saved on 2026-12-15 (when is to be confirmed by the owner); left are the reboot test and the
   decision on the fallbacks: decided 2026-12-15, Cloudflare goes (it answered none of the 262 queries it
   received), DNS4EU stays over IPv6 and IPv4; the owner applies it. The daemons' messages: item 22.

## Site configuration (République-ER6P-configuration)

5. ~~**SSH key**~~ Done 2026-12-12 ([proposed change 3](../République-ER6P-configuration/proposed-changes.md)). Then the
   NTP review (the clock check of proposed change 5 is done: item 3). Legacy GUI ciphers (change 4): pending, minor.
   The WAN firewall changes (1 and 2) are deferred with the direct-to-ONT project (item 16). (2026-12-11)
6. **Run `tools/pull-config.sh` once** and commit the result: checks the script and records the running
   configuration as the router reports it. (2026-12-11)

## Blocking quality

7. **Replay real queries** against the built list (recipe in [blocklists.md](guide/blocklists.md)): what the
   router would block that the Pi-hole did not (subtree semantics), and the reverse. Decide AdguardDNS and TIF
   full/medium with the result. (2026-12-10)
8. **Canary guard in the updater**: refuse a list that blocks a name in a short "must resolve" list or a
   public suffix (`co.uk`, `github.io`, ...), since `local=` blocks subtrees. Sandbox. (2026-12-11)
9. **CNAME cloaking**: measure how much of the Pi-hole's blocking came from deep CNAME inspection (its query
   log marks those as "blocked (CNAME)"); if it matters, follow the `--blocklist` series or add a CNAME check.
   (2026-12-11)

## Software

10. **A current Unbound, static, from source**, with the dnsmasq toolchain (OpenSSL and expat built in, run as
    `nobody`, RFC 5011 trust-anchor tracking). Removes the 2018 code from the data path. Sandbox, then router.
    (2026-12-11) **Sandbox part done 2026-12-12** ([decision 0009](decisions/0009-static-unbound.md)): Unbound
    1.26.3, OpenSSL 3.5.10, expat 2.11.0 and ldns 1.9.2's drill, built and reproduced, installed by the kit,
    run under qemu as `nobody`; CI builds and tests it. Left: the router (it needs the tarball, so a
    pre-release or `router-acceptance.sh --from DIR`; after the phase B soak; check: dnscheck.tools' Ed25519
    row turns from FAIL to PASS, journal 06), and RFC 5011 tracking (a
    writable `auto-trust-anchor-file` seeded from the pinned DS, owned by `nobody`).
11. **Move the dnsmasq pin to the 2.94 release** when it exists; rerun the benchmark. (2026-12-11)
12. **Follow dnsmasq `--blocklist`** (Roman Valls Guimera, v2 in 2026q4/018659): 8 bytes per name and CNAME
    targets. Test if merged. (2026-12-11)
13. **No blocking gap at refresh**: the blocker restarts for about 10 s per refresh, and queries go to Unbound
    unfiltered meanwhile. `servers-file=` is re-read on SIGHUP and, per the man page, accepts `server=` lines, which
    should include `server=/name/` (the same as `local=`; to verify); measure whether a reload is faster and keeps answering. Sandbox, then router. (2026-12-11)
14. **A dedicated user** for each daemon instead of the shared `nobody`, created by the boot hook. (2026-12-11)
15. **A musl build** of the blocker: no NSS question at all, no LGPL static-linking question. (2026-12-11)
19. **Unbound over IPv6** (`do-ip6: yes`). Today every recursive query leaves over IPv4 through two NATs, the
    box's and the ISP's CGNAT, each holding a mapping per random source port; whether they keep Unbound's port
    randomisation (a defence against spoofed answers) is unknown. The router has a working IPv6 path
    (measured 2026-12-12, journal 06), and the reason for `do-ip6: no` was never recorded (it came with the
    kit of 2026-12-10). Router, after the 1.26.3 step, as a change of its own. (2026-12-12)
20. **The template's fallback suggestions** (`localdns/blocker/blocker.conf.in`): 9.9.9.9 has not answered
    French addresses since 2026-11-24 (journal 02), and the comment should give the order rule of journal 06
    (a fallback on a path Unbound does not use first; a silent server is passed only on client retry). With
    the next release. (2026-12-12) Measured since: a third fallback from another operator answered nothing in
    262 tries, and behind the front end a server after a silent one is never reached (journal 06): suggest
    one operator, over both families, rather than a list. (2026-12-15)
21. **The blocker never returns SERVFAIL** (findings section 6, measured in the sandbox 2026-12-12): upstream
    master under `strict-order` drops the SERVFAIL of its last server, so a failing name costs the client one
    timeout (on the router: 5.0 s with `dig`, measured 2026-12-12). Not reported upstream before (archive
    checked 2026-12-12); reported by the owner the same day, [2026q4/018677](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018677.html)
    ([draft and evidence](../upstream/dnsmasq/strict-order-servfail/report.md)). Waiting for an answer. A local patch only if upstream
    declines (policy: [upstream/README.md](../upstream/README.md)). (2026-12-12)
22. ~~**Logs on EdgeOS**~~ Done 2026-12-12: no systemd journal, rsyslog keeps `*.notice;local7.debug`; the
    guides and `router-acceptance.sh` no longer rely on `journalctl`; counters through `servers.bind`.
    Open: whether to keep the daemons' `info` lines (an EdgeOS `system syslog file` rule), owner's choice.
23. **Which names Unbound fails on and a fallback answers.** In the first hours after B1 (2026-12-12), DNS4EU
    answered 4 queries that Unbound had failed. Candidates: zones served only over IPv6 (`do-ip6: no`), the
    age of 1.6.0, the path through the CGNAT. Unbound 1.26.3 has `log-servfail: yes`, which logs each
    SERVFAIL with its reason at error level, so into `/var/log/messages` (`doc/unbound.conf.rst`): add it with
    the 1.26.3 step, and compare the counters before and after each of the steps 10 and 19. (2026-12-12)
    First day: 1.1 % of the blocker's queries failed in Unbound, and DNS4EU answered two fifths of those. That
    share is this site's remaining dependence on public resolvers, which the owner wants as small as
    possible (autonomy is the reason for recursing at all; site notes, 2026-12-13): the goal of this item.
24. **`localdns-status.sh` shows the counters.** The soak reports needed a separate paste for the blocker's
    `servers.bind` counters, the time they start from (the blocker's last restart), and the front end's
    per-server statistics (`USR1`, then `/var/log/dnsmasq.log`). Fold them into the status script with the
    next release; the front end's part only where `/run/dnsmasq/dnsmasq.pid` exists. (2026-12-15)

## Later

16. **Future endeavour, deferred by the owner on 2026-12-11: direct-to-ONT and the WAN firewall.**
    `eth2` with prefix delegation (a stable LAN prefix without the box's DMZ page), together with the firewall
    work it depends on: proposed changes 1 and 2 (IPv4 `WAN_IN`; `WANv6_IN` and DHCPv6 on `eth2`), or a
    zone-based policy instead. Also needs a capture of the box's own DHCP exchange (vendor class, option 16)
    and a fallback the household can perform by moving one cable
    ([NOTES.md](../République-ER6P-configuration/NOTES.md)). Until then, no cable goes into `eth2`. (2026-12)
17. **DNS bypass by clients** (DNS over HTTPS, private DNS): a firewall policy decision. (2026-12-10)
18. **A `.deb` of the kit, published with the releases** (owner's preference, 2026-12-11; not a request to
    Debian, whose archive has had no big-endian MIPS since buster). Measured on the router (2026-12-11): dpkg
    1.18.25; `/config/data/firstboot` does not exist by default; `/etc/ubnt/ubnt-rcS/ubnt-rcS.sh` is the only
    file under `/etc`, `/opt/vyatta`, `/usr/sbin` and `/sbin` that names `install-packages`. Its excerpt
    (pasted by the owner): it names a marker `/etc/ubnt/firstboot`, installs the directory's packages with
    `DEBIAN_FRONTEND=noninteractive dpkg --force-confold --force-confdef -i` (so a changed configuration file
    is kept without a prompt), then runs `run-parts` on `/config/scripts/firstboot.d`, both in the same block;
    its redirection `2>&1 >> /var/log/ubnt-firstboot-pkg-install.log` sends dpkg's errors to the console,
    not to the log. The same function mounts the configuration tree, so it runs before the configuration
    loads (inferred). The block runs only when the marker does not exist, and creates it **before** installing,
    so a failed install is not retried at the next boot. On this router the marker exists, dated Dec 31 2014:
    consistent with its being written while the clock held its 2015 default, not proof. A firmware upgrade
    replaces `/etc`, so the block runs once per installed image (inferred). It runs with the clock at
    `/etc/ubnt/last_time` or 2015-01-01 (same script) and, being early in boot, probably before the network is
    configured, so a maintainer script must need neither the network nor the right time. After item 10 (order
above). Open question: which mechanism owns persistence (dpkg and firstboot for
    the code, `/config` for state only, replacing the `post-config.d` link hook); with the static Unbound
    (item 10) the package carries no library, so nothing can replace EdgeOS's own; build with
    `dpkg-deb -Zxz`, because stretch's dpkg 1.18 cannot read the zstd that Ubuntu's `dpkg-deb` writes by
    default. Neither design has yet been through a firmware upgrade. (2026-12-11)
