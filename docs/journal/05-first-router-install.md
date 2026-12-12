# 05. First install on the router (2026-12-11, evening)

**The test.** The owner published v0.1.0 as a pre-release from the workstation (`build/release.sh`, which
reproduced every committed checksum before publishing). The session wrote `tests/router-acceptance.sh`, phase A
of the runbook as one script with a report, and tested it in the sandbox: the download and verification against
the real release, and every later phase against a fake install.

**The router's answer** (16:21 CET, report pasted by the owner). Everything up to the install passed:
EdgeOS v3.0.1, mips64 kernel and mips userland, the clock right, 2,930 MB free on `/config`, 838 MB of memory
available, ports 5301, 5335 and 5399 free (no pilot running), the archive at commit `091d45d`, both release files
matching their checksums and the checksums committed at that commit. The installer imported the pilot's
directories, unpacked Unbound, and stopped at its own check:

```
/run/localdns-unbound: No such file or directory
unbound-checkconf[23811:0] fatal error: pidfile directory does not exist
ERROR: unbound-checkconf rejected /config/user-data/localdns/etc/unbound.conf
```

Nothing had been started and no unit or boot hook installed; the LAN was not affected (the check runs before
step 7 of `install.sh`).

**Cause.** The morning's change to unprivileged daemons (decision 0006) moved Unbound's pid file into a
directory that systemd creates when the unit starts. Unbound 1.6.0's `unbound-checkconf` checks that the pid
file's directory exists (`smallapp/unbound-checkconf.c`, line 384), and the installer runs it before any unit
exists. The change had been tested with the sandbox's Unbound 1.19, and with installer tests that skipped that
very check.

**Fix.** `pidfile: ""`, which 1.6.0 treats as "no pid file" (`daemon/unbound.c`, lines 448 and 467), and no
`RuntimeDirectory`. A second defect stood behind the first: the installer never replaces a configuration file,
so the faulty `etc/unbound.conf` it had generated would have been kept by a corrected kit. It now updates a file
that is still identical to the example the previous install shipped (keeping a `.prev` copy), and keeps any
file the owner edited.

**The test that was missing.** `tests/test-unbound-qemu.sh` rebuilds the router's userland from Debian stretch
MIPS packages (glibc 2.24, OpenSSL 1.1.0, libevent, with `nsswitch.conf` in `compat` mode), installs the kit in a
fake root, and runs under qemu: the installer's check as root, then the unit's `ExecStartPre` and `ExecStart`
as the unit's user with its descriptor limit and library path; Unbound must answer on its port. It also
replays the router's upgrade situation. Negative control: on the v0.1.0 kit it fails four checks, two of them
with the router's message word for word; on the corrected kit it passes. It runs in CI.

Four traps in writing it, all in the test, not the product:
- killing the background shell left qemu running (the job is now qemu itself, reaped with `wait`);
- a test that queries a port must first prove that the port was free;
- on GitHub's runner, qemu segfaulted running the MIPS `unbound-checkconf`, which passed in the sandbox with the
  same qemu build. With `-L`, a path missing from the sysroot falls back to the host's, and the guest's glibc
  2.24 loader was reading the host's x86 `/etc/ld.so.cache` (seen with `strace` on the host). An empty cache
  in the sysroot fixed it; that the host cache caused the segfault is inferred from that;
- `unbound-checkconf` as `nobody` printed "cannot chdir(<checkout>): Permission denied" and still exited 0:
  the test had inherited a working directory systemd never gives a system unit. It now runs the unit's
  commands from `/`, and an `error:` line fails the check whatever the exit status.

**Second run** (16:55 to 17:08 CET, kit at `c6c4576`, release binary of v0.1.0): 17 PASS, 1 FAIL.

- The installer updated `etc/unbound.conf` ("never edited; the shipped version changed"), kept the owner's
  `sources.conf`, and its check passed. Both daemons started under systemd 232 as uid and gid 65534.
- The updater, started through its unit, fetched five sources (two from the pilot's cache unchanged, three
  updated), built 1,174,320 entries in 216 s, restarted the blocker and probed it: "applied: blocker restarted
  and answering".
- The benchmark confirmed the prediction of journal 04 on the router: 160 to 230 µs per unlisted query at every
  size for upstream's build, against 6,690 µs for the stock 2.85 at full size on the same list, run back to
  back ([findings section 8](../findings/findings.md)). The stock figure reproduced the earlier measurement
  within 1 %; the earlier "knee" did not, which turned out to be a property of the earlier list.
- The EdgeOS dnsmasq kept its process and its configuration (hash) from start to end.
- **The FAIL:** the self-test ran none of its checks: "drill not found (DRILL=env LD_LIBRARY_PATH=
  /config/user-data/unbound-pilot/... drill)". Nothing in the kit writes that value: it is a pilot setting
  left in root's shell: exported by hand earlier in the same login session, since no startup file sets it
  (`grep` over `/root`, `/home`, `/etc/profile*`, `/etc/bash.bashrc`, `/etc/environment` and the pilot's
  directory, 2026-12-11). Two defects met there. The self-test
  checked a command line as if it were a file name (`command -v "$DRILL"`), although it then uses `$DRILL` as a
  command line; and the acceptance script let the operator's environment reach the scripts it tests. The
  updater had not been affected: systemd starts services with an empty environment. Fixed: the self-test checks
  that `$DRILL -v` runs; the acceptance script runs the kit's scripts under `env -i` with systemd's `PATH`, and
  names the variables it ignored. `--check-only` (and a full run with `--no-update`) now also judges the
  updater's last run, which it did not before.

**Third run** (17:35 CET, kit at `83aa402`, `--no-update --no-bench`): **ACCEPTED**, 17 PASS, 1 WARN, 0 FAIL.

- The script named the inherited `DRILL` and ignored it. The installer said nothing about `unbound.conf`: the
  file already matched the shipped version.
- Step 3 judged the updater's last run, the one of the second run, as a success. The WARN: the timer had not
  fired yet (next run Sat 2026-12-12 04:30:44 CET).
- The self-test ran all its checks and passed: through Unbound, `nlnetlabs.nl` NOERROR with the `ad` flag
  and `sigfail.verteiltesysteme.net` (a deliberately broken signature) SERVFAIL, so DNSSEC validation works;
  through the blocker, an unlisted name NOERROR with `ad`; three listed names and a subdomain of one NXDOMAIN;
  `big.oisd.nl`, exempted by `allow.txt`, NOERROR; the router's own resolver (192.168.1.1) NOERROR. The stack
  is not wired to the LAN yet.
- Memory in service: Unbound 11,976 kB resident, the blocker's peak 58,588 kB.

**Reported upstream** the same evening: the owner sent the router figures to dnsmasq-discuss as a reply in
the thread of 9e457b1 ([2026q4/018676](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018676.html);
text and the story of its lost line breaks in [upstream/dnsmasq/tested-by-reply.md](../../upstream/dnsmasq/tested-by-reply.md)).

**Fourth run** (2026-12-12 12:01 CET, `--check-only --no-bench`, after the first unattended refresh):
**ACCEPTED**, 10 PASS, 0 WARN, 0 FAIL.

- The timer fired at 04:31:12 CET (04:20 plus its random delay). The updater fetched five sources (OISD
  updated, four unchanged), built 1,174,582 entries at 04:34:24, installed the list at 04:34:36 and restarted
  the blocker at 04:34:47: 215 s in all, unit result `success`.
- The self-test passed again on the new list, DNSSEC validation included; memory unchanged (Unbound
  11,976 kB, the blocker's peak 58,604 kB); the EdgeOS dnsmasq kept its process and configuration.
- Two defects of the report, not of the kit. The timer's last trigger read "56y 11month 1w 3d 8h 1min
  12.215494s": systemd 232 prints `LastTriggerUSec` as a time span since 1970, which decodes exactly to
  04:31:12 CET. The header named kit `091d45d` (v0.1.0's pin, the script's default) although check mode
  installs nothing and the router runs the kit of `83aa402`. Fixed: the script decodes the span, prints the
  age, warns beyond 26 h, and in check mode names the kit the last full run recorded. The summary's
  benchmark table is the stored one of 2026-12-11, now labelled with its date.

That completed the router checks. **v0.1.1** was published the same day at 11:36 UTC as a full release (tag on
`78ff0c0`; the workstation build reproduced both checksums), notes in
[docs/releases/v0.1.1.md](../releases/v0.1.1.md). `localdns/` at the tag is identical to the kit the router
already runs (`83aa402`), so nothing needs reinstalling.

**Fifth run** (2026-12-12 12:55 CET, `--fetch-only`, the script fetched from the v0.1.1 tag): 7 PASS, but
**the wrong kit**. The copy of the script at the tag defaults to `TAG=v0.1.0`: the default was moved to v0.1.1
in `117f78a`, after the tag, and the session told the owner to fetch the tag's copy without naming the tag.
The run therefore downloaded v0.1.0's kit (`091d45d`, the defective one) into
`/config/user-data/localdns-kit/v0.1.0/kit`, replacing the `83aa402` kit that had been staged there. Nothing
was installed: `--fetch-only` stops before `install.sh`, the running system lives in
`/config/user-data/localdns/` (binaries, configuration, units copied from there to `/etc/systemd/system/`),
and neither the units nor the boot hook read the kit directory (checked in `localdns/install/` and
`localdns/systemd/`). The hazard was a later `install.sh` or `uninstall.sh` run by hand from that directory,
as the guide's undo line says. Fixed: commands name `TAG=v0.1.1`; `release.sh` now refuses to publish a tag
whose acceptance script defaults to another tag; the owner re-fetches v0.1.1 and deletes the v0.1.0 kit.
