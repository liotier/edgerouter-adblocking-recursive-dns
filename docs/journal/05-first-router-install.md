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

**Not yet known.** Everything after the install: the updater on the router, the daemons as `nobody` under the
real systemd 232, the self-test, and the benchmark. Next: the same script, pointed at the corrected kit.
