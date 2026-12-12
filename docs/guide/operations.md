# Operations

Day-to-day use of the stack once it is installed ([deployment.md](deployment.md)). Paths are relative to
`/config/user-data/localdns` (the installer's default; `--home` changes it).

## Layout

| Path | What | Yours to edit? |
|---|---|---|
| `etc/sources.conf` | the blocklist URLs | **yes** |
| `etc/allow.txt` | names that must always resolve (override a blocked parent) | yes |
| `etc/extra-block.txt` | extra names to block | yes |
| `etc/blocker.conf` | the blocker's upstream order, optional public fallbacks, include of the list | yes |
| `etc/unbound.conf` | Unbound configuration (trust anchor, cache sizes) | yes, with care |
| `etc/localdns.conf` | updater limits and self-test names | yes |
| `etc/examples/` | the shipped versions of the above, refreshed at every install, for `diff` | no |
| `var/blocklist.conf` | the generated list (about 30 MB) and `blocklist.conf.prev` | no |
| `var/cache/` | last good copy of every source | no |
| `var/last-run.log`, `var/inputs.sha256` | log and "nothing changed" stamp of the last refresh | no |
| `bin/` | scripts, the blocker binary (upstream dnsmasq, static), wrappers for `drill` and `unbound-checkconf` | no |
| `unbound/` | pinned Debian packages and their extraction | no |
| `systemd/` | unit files (copied to `/etc/systemd/system` at every boot) | no |

The installer never overwrites a file in `etc/` that exists; it tells you when yours differs from the
shipped one.

## The daily refresh

A systemd timer runs `localdns-blocker-update.service` every day at 04:20 with a random delay of up to 30
minutes (`systemctl list-timers localdns-blocker-update.timer`). The service runs
`bin/blocker-update.sh apply`:

1. Download every source in `sources.conf` (one mirror per name is enough; the first URL that works wins).
   A download is kept only if it is not an HTML page and parses to at least `min_entries` names; otherwise
   the last good copy stays.
2. If no input changed since the last successful run (sources, `sources.conf`, `allow.txt`,
   `extra-block.txt`), stop: nothing to do.
3. Build the list: normalise names, drop those covered by a listed parent, add the exemptions (your
   `allow.txt` and the host of every source URL, so that a list can never block its own update).
4. Sanity checks: between `MIN_TOTAL` (300,000) and `MAX_TOTAL` (3,000,000) entries, not more than
   `MAX_SHRINK_PCT` (30 %) smaller or `MAX_GROW_PCT` (50 %) larger than the current list, and accepted by
   `dnsmasq --test`. A failed check **keeps the current list** (exit status 1).
5. Install the list, restart the blocker (about ten seconds of loading, during which the router's front
   end uses Unbound directly and blocking is off), and probe a listed name. If the restart or the probe
   fails, the previous list is put back (exit status 3).

Run it by hand: `systemctl start --no-block localdns-blocker-update.service` and `tail -f var/last-run.log`;
or `bin/blocker-update.sh build` to build and check a list **without** restarting anything (useful after
editing `sources.conf`); add `--force` to ignore the "nothing changed" stamp. A run takes about four
minutes of one core at the lowest priority.

### Why a systemd timer, and the alternatives

A timer was chosen over cron because it: catches up a run missed during downtime (`Persistent=true`; it
needs the timer's state file to survive, otherwise the next scheduled run does the work); spreads the load
(`RandomizedDelaySec`); runs the job at idle CPU and I/O priority with a timeout and an out-of-memory
priority of its own (`Nice`, `IOSchedulingClass`, `TimeoutStartSec`, `OOMScoreAdjust`); cannot overlap with
itself or with a manual run (a `oneshot` service plus a lock in the script); and keeps its history in the
journal and in `systemctl status`. The cost: the unit files live in `/etc`, which a firmware upgrade
replaces, so the boot hook (`/config/scripts/post-config.d/localdns.sh`) recreates them at every boot.

Alternatives, if you prefer them (neither was tried here): plain cron with a line calling
`bin/blocker-update.sh apply` from a `post-config.d` hook that rewrites `/etc/cron.d/` at boot; or EdgeOS's
own `system task-scheduler`, which is part of the saved configuration and survives upgrades by itself
(check its syntax with `?` in configuration mode; it runs an executable on a crontab-style schedule).

## Changing the lists

Edit `etc/sources.conf` (the format is documented at the top of the file), then:

```sh
# bin/blocker-update.sh build          # fetch, parse, check, install var/blocklist.conf; no restart
# systemctl start --no-block localdns-blocker-update.service   # when you are happy: build, restart, verify
```

Before a large change, look at the log line `built N entries`. A change of more than 30 % smaller or 50 %
larger is refused on purpose: raise `MAX_SHRINK_PCT` or `MAX_GROW_PCT` in `etc/localdns.conf` for that
run only, for instance when you add or drop a big list (the log says which limit refused). Removing a source
line also removes its cached copy once the run succeeds.

To try the smaller threat-intelligence list, comment the two `tif` lines and uncomment the two `tif.medium`
lines at the bottom of `sources.conf`. Details and sizes: [blocklists.md](blocklists.md).

## Watching it

- `bin/localdns-status.sh`: services, next refresh, list age and size, source dates, last log lines,
  memory.
- `bin/localdns-selftest.sh` (set `FRONT=192.168.1.1` to include the router's front end): end-to-end checks
  with a pass or fail per line; exit status is the number of failures. Suitable for a scheduled task that
  mails or logs on failure.
- Logs. EdgeOS 3.0.1 keeps no systemd journal (`journalctl`: "No journal files were found"), and its rsyslog
  writes `*.notice;local7.debug` to `/var/log/messages` (read 2026-12-12; this line said `journalctl` before).
  So the daemons' warnings and errors are in `/var/log/messages` (`grep -E 'unbound|dnsmasq'`), but their
  `info` lines (start-up, `SIGUSR1` statistics, Unbound at `verbosity: 1`) are lost; `systemctl status` gives
  states and exit codes only. The refresh keeps its own log, `var/last-run.log` (shown by
  `localdns-status.sh`).
- The blocker's counters per upstream, without any log: `bin/drill -p 5301 servers.bind @127.0.0.1 TXT CH`
  (address, queries sent, failed; reset when the blocker restarts, so at each refresh).
- Router-side upstream statistics: `kill -USR1 $(cat /run/dnsmasq/dnsmasq.pid)`, then the end of
  `/var/log/dnsmasq.log`, where the EdgeOS dnsmasq logs (its generated file sets `log-facility=`; corrected
  2026-12-12, this line said `/var/log/messages`).

## What happens when something fails

| Failure | What the LAN sees | What the stack does |
|---|---|---|
| One source URL down or serving rubbish | nothing | the mirror line is tried, else the cached copy of that source is used; logged as `STALE` |
| Every source down, caches present | nothing | the list is rebuilt from caches; unchanged |
| A source shrinks to nonsense (or changes format) | nothing | download below `min_entries` is rejected; or the total changes by more than 30 %: build refused, current list kept |
| `dnsmasq --test` rejects the new list | nothing | refused, current list kept |
| Blocker fails to restart after a refresh | blocking off for a moment | previous list restored, blocker restarted, exit status 3; the front end uses Unbound meanwhile |
| Blocker crashes | blocking off for seconds | systemd restarts it after 2 s; the front end falls through to Unbound |
| Unbound crashes | DNS slow or failing for seconds | systemd restarts it after 3 s; with `blocker.conf` fallbacks on, queries are answered by the fallback meanwhile |
| Both down | LAN DNS fails | systemd restarts both; with fallbacks on and a working blocker, resolution continues through them |
| The 1.1 M list outgrows memory | the blocker is killed by the address-space limit and restarts in a loop | raise `LimitAS` in the unit or shrink the list; see `localdns-status.sh` |
| `/config` full | refresh fails (cannot write) | the old list stays; free space (`df -h /config`) |

## Things to know

**Clock at boot.** DNSSEC validation needs the right time. What EdgeOS 3.0.1 does, read on the ER-6P on
2026-12-11:

- early in boot, `/etc/ubnt/ubnt-rcS/ubnt-rcS.sh` sets the clock from `/etc/ubnt/last_time`, or to
  2015-01-01 00:00 if that file does not exist;
- at shutdown, `do_stop` in `/etc/ubnt/ubnt-init/ubnt-init.sh` writes the current time (to the minute) to
  that file, and also to `/root.dev/w/etc/ubnt/last_time`, commented "save time at reboot after upgrade";
- every day at 06:25 (`/etc/crontab`), `/etc/cron.daily/ubnt-time` writes it too.

So after a clean reboot the clock starts at the shutdown time, a minute or so behind; after a power cut, at
the last 06:25, up to a day behind; after a reset to defaults or a fresh install, in 2015, as the login
banner seen after a reset of an ER-X suggests ("Last login: Thu Jan 1 00:18:33 2015"). After a firmware
upgrade it depends on the **old** image's shutdown script, which writes into the new image's layer only if
it has that second line (inferred from the comment): on this router the firstboot marker of the running
image is dated Dec 31 2014, which suggests that its first boot did start at the 2015 default.

A clock that is behind is not fatal: Unbound accepts a signature whose inception lies in the future by up to
a tenth of its validity period, clamped between 1 h and 24 h by default (`val-sig-skew-min`/`-max`;
`validator/val_sigcrypt.c` lines 1231 to 1248 of the
[1.6.0 tarball](https://nlnetlabs.nl/downloads/unbound/unbound-1.6.0.tar.gz), SHA-256 `6b7db874...`, as published;
the same rule at lines 1572 to 1589 of 1.26.3, read 2026-12-12).
Validity periods measured on 2026-12-11: the root 13 days, `nl` and `nlnetlabs.nl` 28 days (24 h tolerated),
`cloudflare.com` 2 days (5 h tolerated, but its inception was backdated by a day). So after a clean reboot,
and probably after a power cut, validation works before NTP answers (inferred, untested). When the clock is
days behind (2015, or a router left off for days), nothing validates: until NTP has answered, Unbound
sees every signature as not yet valid and fails everything signed, **including the proof that an unsigned zone is unsigned**: in practice it resolves
nothing. Whether NTP itself can resolve its server names then depends on the router's own resolver path,
`/etc/resolv.conf`:

- if it lists the ISP box or another external server (the usual case when the WAN's DHCP option
  `name-server update` is set), NTP is independent of this stack and the clock is fixed within a minute;
- if it lists `127.0.0.1` (the stack), NTP and Unbound wait for each other: a deadlock that only the
  public fallback in `blocker.conf`, or an NTP server configured by address, breaks.

Check both right after a reboot: `date` and `cat /etc/resolv.conf` (on the ER-6P of this repository, on
2026-12-11: the ISP box, `192.168.0.1`). Until that check has been done once on
your router, keep the fallback on.

**Root trust anchor.** `etc/unbound.conf` pins the root zone's KSK-2024 (key tag 38696) as a DS record.
This fixed anchor does not follow a root key rollover (RFC 5011 tracking, `auto-trust-anchor-file`, needs a
file that Unbound can write: not set up yet, backlog item 10). When the root zone publishes a new KSK,
validation starts failing (SERVFAIL for everything signed) once the old key is retired: add the new DS as a
second `trust-anchor:` line (IANA publishes the root anchors at https://www.iana.org/dnssec/files). The
fallback again turns that into a degraded service instead of an outage.

**Firmware upgrades.** An EdgeOS upgrade replaces the root file system but keeps `/config`. The boot hook
recreates the units and starts the stack. After an upgrade run `bin/localdns-status.sh` and the self-test; a
newer system may differ in systemd or kernel details. The blocker binary is static, so it does not depend
on the system's libraries; neither do Unbound and drill, static too since the 1.26.3 kit (v0.1.x used
libraries extracted from stretch packages, independent of the system's as well).

**Flash wear.** A refresh in which every source changed writes about 100 MB to `/config` (the new list,
the previous list kept as `.prev`, the changed source copies). Most days only some sources change. The
builder works in `$TMPDIR` or `/tmp`, which is a RAM file system on EdgeOS (a 487 MB tmpfs on the author's router; check with `df /tmp`). If you want fewer writes, run the refresh weekly
(`OnCalendar=weekly` in the timer, then `systemctl daemon-reload`).

**Memory.** Measured at rest on the router: Unbound about 12 MB, the blocker about 60 MB for 1.2 M entries
(about 50 bytes per entry). The builder's peak was not measured; the unit makes it the first victim of
the out-of-memory killer (`OOMScoreAdjust=800`).

**Blocking mode.** Listed names answer NXDOMAIN, not `0.0.0.0`. A name listed in `allow.txt`, or an
exempt list host, is forwarded to Unbound as usual.

**Reload does not reload.** `SIGHUP` does not re-read `conf-file` lines of `local=`: a new list always
needs a restart of the blocker, which is what the refresh does.

## Uninstalling

First undo the wiring (deployment.md, "Rolling back": `load` then `commit` if you had not saved, else set the
old `name-server` entries and delete the two `options`), then:

```sh
# /config/user-data/localdns-kit/localdns/install/uninstall.sh          # keeps etc/ and var/
# /config/user-data/localdns-kit/localdns/install/uninstall.sh --purge  # deletes the install root
```

That is the kit copied by hand (deployment.md, phase A by hand). After `router-acceptance.sh` the kit is in
`/config/user-data/localdns-kit/<tag>/kit/`: use the tag that was installed, never v0.1.0's kit.

The uninstaller refuses to purge a directory that does not contain `bin/blocker-update.sh`.
