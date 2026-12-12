# CLAUDE.md

Instructions for Claude Code (and any other assistant) working in this repository. Read
[docs/journal/lessons.md](docs/journal/lessons.md) too: it lists the mistakes already made here.

## What this is

A router-local recursive resolver with DNS ad blocking for a Ubiquiti EdgeRouter 6P (`localdns/`), the
research behind it (`docs/`, `bench/`, `build/`), an upstream ledger (`upstream/`), and the owner's own router
configuration (`République-ER6P-configuration/`). Start with [README.md](README.md) and
[docs/BACKLOG.md](docs/BACKLOG.md).

## How work on the router happens

- The router is **in production** and is not reachable from a repository session. The owner runs every
  command and pastes the output back. Give commands in copyable blocks, say what each changes, and how to
  undo it.
- EdgeOS configuration changes: `configure`, `compare`, `commit` (live, reversible), test, then `save`. Never
  propose `save` in the same step as an untested change. A failed `commit` may still apply part of the change;
  `load` replaces the whole candidate. In configuration mode, operational commands need the `run` prefix.
- Do not run `localdns/install/` or `bench/` scripts against anything but a fake root or the sandbox.

## Branches and releases

- All work happens on the session's `claude/` branch; `main` is tidied up at the end, by the owner's decision.
  Do not open pull requests into `main` unless asked.
- Cloud sessions cannot create GitHub releases (the gateway answers HTTP 403, "not permitted for this session
  type", even with an admin token). Prepare the assets and notes and hand them to the owner:
  [docs/RELEASING.md](docs/RELEASING.md).
- Deferred by the owner (2026-12-11): the direct-to-ONT project and the WAN firewall changes. Do not propose
  them again before the owner reopens them ([docs/BACKLOG.md](docs/BACKLOG.md), item 16).

## Hard rules

- **No credentials in git.** Anything from the router goes through
  `République-ER6P-configuration/tools/sanitize.sh` (which deletes credential nodes and refuses to output
  anything hash-like). Never copy a password hash, a key or a plaintext password into a file or a reply,
  even from a paste. The raw GUI backup (`edgeos_*.tar.gz`) never enters the repository.
- **Public is a decision, not a default.** The owner published the router's addressing, prefixes and ISP
  identification strings in `République-ER6P-configuration/`. Nothing else personal: no employer, no names of
  household members, no query logs or blocklist exports from the household, no device inventory
  (`dhcpd.leases`). Generic docs use documentation addresses or the router's own published ones.
- **Nothing is sent upstream by the assistant.** Mailing-list posts are drafts in `upstream/`; the owner sends.
- **Binaries are release assets**, not commits (`.gitignore`); only their `.sha256` is tracked.

## Before changing third-party software

Check upstream's **master and the current mailing-list archive** first:
`git clone https://thekelleys.org.uk/git/dnsmasq.git` (`git://` is blocked here),
`git log <last-tag>..master -- src/<file>`, and the quarter's thread index at
`https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/`. This project once spent a day fixing a bug that
upstream had fixed twelve days earlier. Prefer configuration to patches. Policy for patches: [upstream/README.md](upstream/README.md).

## Facts about the target (EdgeOS 3.0.1 on the ER-6P)

- Debian 9.13 userland, glibc 2.24, **32-bit big-endian o32 MIPS** on a 64-bit kernel (`uname -m` says
  `mips64`; `dpkg --print-architecture` says `mips`), systemd 232, BusyBox 1.27.2.
- No systemd journal; rsyslog keeps `*.notice;local7.debug` in `/var/log/messages`, so `info` lines are lost
  (read 2026-12-12). The blocker's per-server counters: `drill -p 5301 servers.bind @127.0.0.1 TXT CH`.
- Missing or limited: no `dig` (use the `drill` wrapper in `/config/user-data/localdns/bin/`), no `timeout`,
  BusyBox `sha256sum` has no `--ignore-missing`, no memory cgroup (use `LimitAS`).
- `/etc/nsswitch.conf` is `compat`: a static glibc binary cannot resolve user names (use `--user= --group=` and
  systemd `User=`). Test static binaries under that configuration (qemu-user `-L` with a fake `etc/`).
- Only `/config` survives a firmware upgrade; `/config/scripts/post-config.d/` runs at boot.
- Octeon offload is `system offload ipv4|ipv6 forwarding`; `hwnat` is MediaTek-only and rejected.
- At boot, `/etc/ubnt/ubnt-rcS/ubnt-rcS.sh` sets the clock from `/etc/ubnt/last_time` (2015-01-01 if missing),
  which shutdown and a daily cron job (06:25) rewrite (read 2026-12-11): a clean reboot starts about a minute
  behind, a power cut up to a day, a reset in 2015. Unbound tolerates up to 24 h of skew for long-lived
  signatures; beyond that, DNSSEC validation waits for NTP.
- The EdgeOS dnsmasq reports 2.85, but its package is `2.90-2+t5862402.er.3.0.1` (Debian's 2.90 rebuilt by
  Ubiquiti; read 2026-12-12). Measured: `strict-order` falls through only on client retry, and on SERVFAIL only
  for clients without EDNS. Upstream master under `strict-order` sends no reply at all when its last server
  answers SERVFAIL (sandbox and router, 2026-12-12): the blocker does this.

## Commands

```bash
export LC_ALL=C.UTF-8      # ShellCheck crashes on the accented directory name in a C locale
make lint                  # bash -n + shellcheck
make test                  # tests/test-updater.sh and the sanitizer tests (DNSMASQ_TEST_BIN=/usr/sbin/dnsmasq for apply tests)
make binary                # needs gcc-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu
make check-binary
```

Native comparison of dnsmasq builds: `build/dnsmasq/tests/equiv_test.py conf binA binB [extra.conf]` (run with
`python3 -I`). Static MIPS binaries run under `qemu-mips`.

## Writing

- English; plain, precise; figures with units; links to sources. No em dashes.
- Mark every claim as measured (where, when), inferred, or untested. Date facts that can change.
- Record a work session as a journal entry (`docs/journal/`), a design choice as a decision record
  (`docs/decisions/`), a result with its evidence in `docs/findings/`, and update `docs/BACKLOG.md`.
- When a fact in an older document turns out wrong, correct it in place and say so; do not leave two versions.
