# Deployment runbook (EdgeRouter 6P, EdgeOS 3.0.1)

For a router that is **in production**. The procedure is in three phases; only phase B touches the
EdgeOS configuration, and it is reversible until you `save`. Total hands-on time: about 45 minutes, plus
a soak period of two or three days. Do phases A and B at a quiet hour, from an SSH session opened **by IP
address** (`ssh admin@192.168.1.1`), not by name: if DNS misbehaves you must still be able to log in.

**Run so far on the ER-6P of this repository** (as of 2026-12-16): phase A on 2026-12-11, phase B on
2026-12-12, a three-day soak without incident; phase C: the configuration is saved and the fallbacks are
decided, the reboot test is still to come ([journal 06](../journal/06-phase-b-and-a-current-unbound.md)).
That run used the v0.1.1 kit (Unbound 1.6.0 from Debian stretch). This runbook describes the current kit,
with a static Unbound 1.26.3, which is not yet released and has not yet run on a router.

| Phase | What | Effect on the LAN | Undo |
|---|---|---|---|
| A | Install the stack under `/config/user-data/localdns`, start Unbound and the blocker on loopback | none: nothing uses them yet | `install/uninstall.sh` |
| B | Point the router's dnsmasq at them; `commit` without `save` | LAN DNS now goes through the stack | `load` + `commit`, or a reboot |
| C | After the soak: `save`, reboot test, decide about the public fallbacks | none | as B, then save again |

Conventions: `$` is a shell on your workstation, `#` a root shell on the router (`sudo -i`), `vbash>` the
EdgeOS configuration mode (`configure`). The router is `192.168.1.1`. Commands that print the EdgeOS
configuration can print password hashes: **redact before pasting anywhere**.

## Before you start (read-only)

```sh
# df -h /config                 # at least 250 MB free (the stack needs about 150 MB)
# free -m                       # about 840 MB available expected
# date; show ntp                # clock right? (see "Clock at boot" in operations.md)
# cat /etc/resolv.conf          # the router's OWN resolver path: note it (operations.md, "Clock at boot")
# uname -m                      # mips64
# pgrep -af 'unbound|dnsmasq'   # note PIDs: the EdgeOS dnsmasq, and any pilot processes of yours
```

If an earlier pilot is still running (Unbound on 127.0.0.1:5335 or a blocker on 5301), stop **those
processes only** (check each command line first; never kill the EdgeOS dnsmasq, which runs as user `dnsmasq`):

```sh
# pgrep -af 'unbound-pilot|dnsmasq-blocker'
# kill <pid> <pid>
```

## Phase A: install (no effect on the LAN)

**As one script.** [`tests/router-acceptance.sh`](../../tests/router-acceptance.sh) does steps 1 to 6 below
for a published release and checks each: it downloads the repository archive at the release's commit and the
release files, verifies them against the checksums committed at that commit, runs `install.sh` (importing the
pilot's directories when present), runs the updater once, checks that both daemons run as `nobody`, runs the
self-test, checks that the EdgeOS dnsmasq kept its process and its configuration, benchmarks the release
binary **and the EdgeOS dnsmasq on the same list**, and writes a report to
`/config/user-data/localdns-kit/acceptance-<date>.txt`. About 25 minutes; run it under `nohup` so that a
dropped SSH session does not stop it half-way:

```sh
# mkdir -p /config/user-data/localdns-kit && cd /config/user-data/localdns-kit
# curl -fsSLO https://raw.githubusercontent.com/liotier/edgerouter-adblocking-recursive-dns/v0.1.1/tests/router-acceptance.sh
# TAG=v0.1.1 nohup bash router-acceptance.sh > /config/user-data/localdns-kit/acceptance.out 2>&1 &
# tail -f /config/user-data/localdns-kit/acceptance.out
```

Always name the release with `TAG=`: the copy of the script at the v0.1.1 tag was written before that tag
existed and defaults to v0.1.0, whose kit is defective (corrected 2026-12-12; from the next release on,
`release.sh` refuses a tag whose script defaults to another one). The script keeps each release's files in
`/config/user-data/localdns-kit/<tag>/`.

It stops before changing anything if the clock is wrong, if ports 5301, 5335 or 5399 are held by something
else (a pilot), or if the router's dnsmasq already forwards to the stack. `--fetch-only` downloads and
verifies without installing; `--check-only` re-runs the checks later (after the first unattended 04:xx
refresh, for example); `--help` lists the rest. `KIT_COMMIT=<commit>` takes the kit from a later commit than
the release's, with the release's binary (the commit must record the same binary checksum: checked). The
steps below are the same work by hand.

1. Get the kit onto the router. From a workstation with a clone of the repository, after putting the
   blocker binary and the Unbound tarball into `localdns/dist/` (from a GitHub release, or `make binary` and
   `make unbound`: [building.md](building.md); release [v0.1.1](https://github.com/liotier/edgerouter-adblocking-recursive-dns/releases/tag/v0.1.1)
   predates the Unbound tarball: its kit installs Debian stretch's Unbound 1.6.0 instead):

   ```sh
   $ make check-binary
   $ ssh admin@192.168.1.1 mkdir -p /config/user-data/localdns-kit
   $ scp -r localdns bench admin@192.168.1.1:/config/user-data/localdns-kit/
   ```

   `localdns/` is self-contained (installer, scripts, units, templates, `dist/`); `bench/` is for step 5.

2. Install. If you ran the pilot, `--import-pilot` reuses its list, its source copies and your
   `sources.conf`, so the blocker starts at once. Without it the installer builds the list in the
   background (about four minutes). It downloads nothing: the blocker and Unbound come from `dist/`, checked
   against their `.sha256`.

   ```sh
   # cd /config/user-data/localdns-kit/localdns
   # ./install/install.sh --import-pilot /config/user-data/blocker
   ```

   Read what it prints: it states which of your files it kept, what it created, and that the EdgeOS
   configuration was not touched. It is idempotent: run it again after an upgrade of the repository.

3. Check the stack on loopback:

   ```sh
   # /config/user-data/localdns/bin/localdns-selftest.sh
   # /config/user-data/localdns/bin/localdns-status.sh
   ```

   Expected: every line `PASS`; the blocker listing about 1.1 million entries; `unbound` about 12 MB resident,
   the blocker about 60 MB. A `WARN` about the DNSSEC test name means the test zone may have vanished:
   change `SELFTEST_BOGUS` in `etc/localdns.conf` (it is not an outage).

4. Run the updater once by hand, to see the real path work (about four minutes at low priority; the LAN
   keeps resolving through the old chain meanwhile):

   ```sh
   # systemctl start --no-block localdns-blocker-update.service
   # tail -f /config/user-data/localdns/var/last-run.log
   ```

   Expected last lines: `blocklist unchanged` or `installed ... applied: blocker restarted and
   answering`. If it ends with `REFUSED` or `APPLY FAILED`, read the line above it; the previous list stays
   in service in every case.

5. **Confirm the new binary's performance on the router** before any wiring. The figures behind the design
   were measured with a patched 2.91 that is no longer shipped; the shipped upstream build is expected to
   behave the same, and this is where that expectation is tested (about 4 minutes, loopback only, port 5399):

   ```sh
   # cd /config/user-data/localdns-kit/bench
   # sed -n 's|^local=/\(.*\)/$|\1|p' /config/user-data/localdns/var/blocklist.conf > /tmp/domains.txt
   # DRILL=/config/user-data/localdns/bin/drill ./dm-knee-test.sh /tmp/domains.txt /config/user-data/localdns/bin/dnsmasq-blocker
   ```

   Expected: `cpu_us/q` about 200 in every row (measured on 2026-12-11: 160 to 230 from 1,000 to 1,174,320
   entries; the stock 2.85 reached 6,690 on the same list). A row
   far above that means the upstream fix does not behave on this CPU as predicted: stop and keep the stack
   unwired. Our numbers were reported upstream on 2026-12-11 ([2026q4/018676](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018676.html)).
   Then `rm /tmp/domains.txt`.

6. Check that both daemons run unprivileged (new since the pilot, which ran them as root):

   ```sh
   # ps -o user,pid,args -C unbound,dnsmasq-blocker
   ```

   Expected: `nobody` for both. If `localdns-unbound` fails to start, `systemctl status localdns-unbound` gives
   its exit status and `grep unbound /var/log/messages | tail` its errors (EdgeOS keeps no systemd journal); the quick way back is to delete the `User=`/`Group=` lines of
   `/config/user-data/localdns/systemd/localdns-unbound.service` and run `localdns-boot.sh` (and tell the
   project: Unbound 1.6.0 ran as `nobody` on the router, the static 1.26.3 has not yet).

Stop here if you want to wait for the 04:xx timer (`systemctl list-timers localdns-blocker-update.timer`)
and see one unattended refresh work before phase B. That is the conservative path.

## Phase B: wire the router's dnsmasq (reversible until `save`)

### B0. Read the current wiring (read-only)

```sh
$ ssh admin@192.168.1.1
vbash> configure
vbash# show service dns forwarding          # REDACT before pasting; shows name-servers and options
vbash# exit
# ps -eo pid,user,args | grep '[d]nsmasq'   # note the config file the EdgeOS dnsmasq was started with
# cat /etc/dnsmasq.conf                      # the generated file (name may differ: use the path from ps)
# cat /etc/resolv.conf
```

What you are looking for, because it decides what B2 must do (none of this was inspected before this
runbook was written, so read it, do not assume):

- Which `server=` lines exist, and in which order. `options strict-order` means that order is the order of
  trial.
- Whether `dhcp` or `system` name-server sources are in use (`resolv-file`, `no-resolv`, servers learned
  from the WAN DHCP lease): they must not add servers in front of or beside the two local ones.
- What `/etc/resolv.conf` lists: the router's **own** resolver, used by NTP at boot and by the updater's
  downloads. It should be an external server (typically the ISP box, from the WAN's DHCP option
  `name-server update`), and phase B must leave it so: do not point `system name-server` at the router
  itself ([operations.md](operations.md), "Clock at boot").
- Whether `options` lines are accepted as raw lines and emitted in the generated file. If `commit` rejects
  an option, stop and use [Alternatives](#alternatives-if-options-are-refused-or-reordered).

**Local names on the Pi-hole.** Today the router forwards everything to the Pi-hole first. If the Pi-hole
holds local DNS records (names that exist only there), they will stop resolving when the router no
longer asks it. On the Pi-hole host, adapt to your version:

```sh
$ docker exec pihole sh -c 'cat /etc/pihole/custom.list /etc/dnsmasq.d/*.conf 2>/dev/null'     # v5
$ docker exec pihole sh -c 'pihole-FTL --config dns.hosts; pihole-FTL --config dns.cnameRecords' # v6
```

Names found there need a home on the router, for instance
`set system static-host-mapping host-name nas.lan inet 192.168.1.2` in configuration mode. Do this before B2.

### B1. Optional, recommended for the trial: public fallbacks inside the blocker

Edit `/config/user-data/localdns/etc/blocker.conf`: remove the `#` before `server=1.1.1.1` (or the public
resolver you accept as a safety net), then `systemctl restart localdns-blocker`. The reasons, and what it
costs in privacy, are in the file and in [architecture.md](architecture.md). Keep them on until phase C.
With several, order matters: the blocker moves past a server at once only on SERVFAIL, REFUSED or a local
send error, and past a silent one only when the client retries. Put first a resolver reached over a path
Unbound does not use: with `do-ip6: no`, an IPv6 address. The ER-6P of this repository uses DNS4EU over IPv6,
DNS4EU over IPv4, then Cloudflare over IPv6, each tested from the router first with `drill @ADDRESS`
([journal 06](../journal/06-phase-b-and-a-current-unbound.md)).

### B2. Point the router's dnsmasq at the stack

The two local servers go through `options` because `name-server` takes plain addresses without a port.
They must be the only upstreams, in this order (`#5301` before `#5335`; they also sort in that order
alphabetically; EdgeOS 3.0.1 wrote them in the order they were set, after the existing `strict-order`, measured
on 2026-12-12). Using the address list
from B0, in configuration mode:

```
vbash# delete service dns forwarding name-server <each address shown by B0>
vbash# set service dns forwarding options 'server=127.0.0.1#5301'
vbash# set service dns forwarding options 'server=127.0.0.1#5335'
vbash# set service dns forwarding options no-resolv
vbash# commit
```

**`no-resolv` must be an option of its own.** EdgeOS's generator (`/opt/vyatta/sbin/vyatta-dns-forwarding.pl`,
EdgeOS 3.0.1, read on 2026-12-12) writes `no-resolv` only when a `name-server`, `system`, `dhcp` or public
name-server source is configured; `options` lines do not count. With every `name-server` deleted and no such
option, dnsmasq would fall back to its default `resolv-file`, `/etc/resolv.conf`, and forward to the servers
listed there as well (on the ER-6P of this repository, the ISP box): past the blocker.

**Do not `save`.** `commit` makes it live for now; the saved configuration is untouched, which is your
safety net. The `commit` restarts the EdgeOS dnsmasq: expect a one second DNS blip.

Then check the generated file: the two `server=127.0.0.1#...` lines must be there, in that order,
`no-resolv` must be there, and no other `server=` line.

```sh
# grep -n 'server=\|strict-order\|resolv' /etc/dnsmasq.conf
```

If a `name-server` entry cannot be removed (the commit complains that one is required), see
[Alternatives](#alternatives-if-options-are-refused-or-reordered).

### B3. Verify from a client and from the router

From a workstation on the LAN (any resolver tool; `dig` shown):

```sh
$ dig @192.168.1.1 doubleclick.net | grep -E 'status|ANSWER:'     # a listed name: NXDOMAIN
$ dig @192.168.1.1 example.net     | grep -E 'status|ANSWER:'     # an unlisted name: NOERROR
$ dig @192.168.1.1 sigfail.verteiltesysteme.net | grep status      # broken DNSSEC: SERVFAIL (or silence, see below)
$ time dig @192.168.1.1 www.wikipedia.org +short                    # first, uncached: tens to hundreds of ms
```

(`doubleclick.net` is on the default lists; any name you know to be listed will do.) A blocked name now
answers NXDOMAIN, where the Pi-hole answered `0.0.0.0`: clients treat both as a failure to connect.
Through the EdgeOS dnsmasq the `ad` bit is not passed to clients; validation happens in Unbound
regardless. A name Unbound answers with SERVFAIL (bogus DNSSEC, a broken delegation) fails **late**, not at
once: under `strict-order` the blocker sends no reply when its last server fails (upstream behaviour,
[findings.md](../findings/findings.md), section 6), so the client times out once (1 to 5 s, by system) and its
retry goes through the front end to Unbound directly (measured on the router, 2026-12-12: `dig`, whose timeout
is 5 s, took 5.0 s; the blocker alone never answered); a client without EDNS may get no reply at all. `dig`
then shows SERVFAIL with the query time of its last try only: time the whole command.

On the router:

```sh
# FRONT=192.168.1.1 /config/user-data/localdns/bin/localdns-selftest.sh      # also tests the front end
# kill -USR1 $(cat /run/dnsmasq/dnsmasq.pid); sleep 1; tail -15 /var/log/dnsmasq.log
```

The EdgeOS dnsmasq logs to `/var/log/dnsmasq.log` (`log-facility=` in its generated file, read on
2026-12-12; this step said `/var/log/messages` before). The `-USR1` statistics list each upstream with "queries sent"; both loopback servers must appear, the blocker
with nearly all of the traffic. If a public address appears, the wiring is wrong: roll back and read B0
again. To watch live that the chain is used:

```sh
# /usr/sbin/tcpdump -ni lo -c 20 'udp port 5301 or udp port 5335'
```

### B4. Soak (two or three days)

Use the network normally. Look at, once a day: `localdns-status.sh` (both services active, the last refresh
`Result: success`, blocklist date moving), `free -m`, the browsing experience. The blocker's counters per
upstream (address, queries sent, failed; they restart with the blocker at each nightly refresh, between 04:20
and 04:50):

```sh
# /config/user-data/localdns/bin/drill -p 5301 servers.bind @127.0.0.1 TXT CH | grep TXT
```

Unbound's "failed" is how often it answered SERVFAIL or REFUSED; a fallback's queries minus its failures is
how often it answered in Unbound's place. Expect to meet false
positives (a site or app that needs a listed name): add the name to `etc/allow.txt` and run
`systemctl start localdns-blocker-update.service`; a parent domain on a list blocks all its subdomains
(subtree semantics; see [blocklists.md](blocklists.md)).

### Rolling back (any time before `save`)

```
vbash# load
vbash# commit
```

`load` reloads the saved configuration (check with `show service dns forwarding` that the old name-servers
are back, and that the two `options` lines are gone). Equivalent and cruder: `reboot`. If the saved
configuration is not what you want either, put the old state back by hand: delete the two `options`, `set
service dns forwarding name-server` for each previous address in the previous order, `commit`. The stack
keeps running harmlessly on loopback.

## Phase C: make it permanent

1. After the soak: `vbash# save`.
2. **Reboot test**, at a quiet hour, with the blocker's fallbacks **still on**: `reboot`, then watch DNS
   recover without help (`localdns-status.sh`, then browse). This proves the boot hook starts both
   services and shows how long DNS is down: the front end's only servers are the two local daemons, so
   nothing answers until one of them has started; once the blocker runs, its fallbacks answer what Unbound
   cannot validate while the clock is wrong. Check `date` right after boot: see "Clock at boot" in
   [operations.md](operations.md). (Corrected 2026-12-13: this step said the front end falls through to a
   fallback, which it no longer has after B2.)
3. Decide the fallbacks. Without them, no public resolver is ever contacted, which is the point of the
   project; with them, a clock or trust-anchor problem degrades instead of breaking DNS, and names Unbound
   fails on may still resolve. Their use is visible in the blocker's counters (`servers.bind`; it keeps no
   query log): on the ER-6P of this repository, the first and the fourth day both showed 1.1 % of queries
   failed by Unbound, of which DNS4EU answered 38 % and Cloudflare, third, none in 262 tries
   ([journal 06](../journal/06-phase-b-and-a-current-unbound.md)). A fallback placed after a server that
   stops answering is not reached: under `strict-order` the blocker passes a silent server only when its
   client resends, and the front end sends the resend to Unbound instead (inferred).
4. The Pi-hole is no longer in the chain. Clients that were configured to use it directly are unaffected;
   if nothing else uses it, retire it or keep it as a statistics dashboard.

## Alternatives if `options` are refused or reordered

- **Commit refuses `options`, or the generated file lacks them.** Keep one `name-server` entry that points
  at the blocker's host and use the blocker as the only upstream through a different mechanism: EdgeOS
  allows extra dnsmasq configuration in `/etc/dnsmasq.d/*.conf` on some builds (check B0: the generated
  file has a `conf-dir=` line if so), which is **not** persistent across firmware upgrades: put the file
  under `/config/user-data/` and link it from a `post-config.d` script.
- **The two local servers come out in the wrong order** (only possible if EdgeOS does not keep what you
  type and does not sort): put only `server=127.0.0.1#5301` in the front end. The blocker already falls
  back to Unbound (`blocker.conf`), so one upstream is enough; you lose only the fail-open path while the
  blocker restarts (a few seconds at a list refresh, during which clients retry).
- **Neither works:** do not improvise on a production router. Stop at phase A, keep the stack as a
  second resolver for testing (`dig @127.0.0.1 -p 5301 ...` on the router), and open an issue with the output
  of B0.

## What a successful end state looks like

- `systemctl is-active localdns-unbound localdns-blocker localdns-blocker-update.timer` prints three `active`.
- The EdgeOS configuration has no `name-server` entry and three new `options` lines, the two servers and
  `no-resolv` (plus `strict-order`, the cache size and the rest, unchanged).
- A listed name gives NXDOMAIN, an unlisted one gives NOERROR, through `192.168.1.1`.
- The next morning, `var/last-run.log` shows a run at about 04:20 to 04:50.
