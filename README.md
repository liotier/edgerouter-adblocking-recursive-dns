# edgerouter-adblocking-recursive-dns

Shoehorning **ad blocking and recursive, DNSSEC-validating name resolution aboard a Ubiquiti EdgeRouter 6P**,
so that the LAN keeps resolving when every other box, every public resolver and every blocklist server is
gone. Unbound recurses; a second dnsmasq holds a million-name blocklist; the router's own dnsmasq stays in
front, unchanged.

```
LAN clients -> EdgeOS dnsmasq :53 (unchanged: cache, local names)
                  |-> 1st: blocker 127.0.0.1:5301  (upstream dnsmasq, static; NXDOMAIN for listed names)
                  |          \-> Unbound 127.0.0.1:5335 (+ optional public fallbacks, off by default)
                  \-> 2nd: Unbound 127.0.0.1:5335  (when a client asks again: strict-order)
```

**Status (2026-12-16): in production on one router, not yet proven under stress.** Since 2026-12-12 the
author's ER-6P resolves its whole LAN through this stack, with the v0.1.1 kit; the configuration is saved,
and the Pi-hole it replaced receives nothing. Three days of household traffic passed without a complaint or
a restart: 323,198 queries, about 1.1 per second on average; Unbound answered 98.9 % of what the blocker
asked, and the public fallback (DNS4EU) 38 % of the rest
([journal 06](docs/journal/06-phase-b-and-a-current-unbound.md)). Not yet tried: a reboot of the router, a
firmware upgrade, load beyond a household's (only the blocker alone was benchmarked), and the next kit
(static Unbound 1.26.3, built and tested under qemu, unreleased). Known defect: a name that fails everywhere
gets no reply from the blocker, so the client waits for its own retry (upstream dnsmasq behaviour, reported).
Next steps: [docs/BACKLOG.md](docs/BACKLOG.md).

## What is in this repository

| Part | Path | For |
|---|---|---|
| **The kit** | [`localdns/`](localdns/) | what goes onto the router: installer, fail-safe list updater, systemd units, Unbound configuration, the blocker binary (release asset) |
| **The guide** | [`docs/guide/`](docs/guide/) | users: [concepts](docs/guide/concepts.md), [deployment runbook](docs/guide/deployment.md) (ER-6P), [operations](docs/guide/operations.md), [blocklists](docs/guide/blocklists.md), [other routers](docs/guide/other-routers.md) |
| **The research** | [`docs/findings/`](docs/findings/), [`bench/`](bench/), [`build/`](build/) | what was measured and how, the benchmark scripts, the reproducible build |
| **The story** | [`docs/journal/`](docs/journal/), [`docs/decisions/`](docs/decisions/) | how it went, mistakes included; why each choice was made |
| **Upstream** | [`upstream/`](upstream/) | what was found in upstream software, what was sent, what is followed |
| **One real router** | [`République-ER6P-configuration/`](République-ER6P-configuration/) | the author's own ER-6P: sanitized configuration, notes, proposed changes |

## Findings in brief

- A million-name `local=` list in dnsmasq up to 2.93 costs **6.7 ms of CPU per query** for unlisted names on
  the ER-6P's 1 GHz core, because of a linear scan in `lookup_domain()`. This project found and patched it
  on 2026-12-10, then discovered that **upstream had already fixed it** (commit 9e457b1, committed 2026-11-29).
  The blocker is now unmodified upstream dnsmasq built from a signed commit: identical replies and identical
  CPU to our patch on x86, and on the router 160 to 230 µs per unlisted query at every list size, against
  6,690 µs for the router's own dnsmasq on the same list (2026-12-11). [findings](docs/findings/findings.md), [upstream](upstream/dnsmasq/README.md)
- A static glibc binary cannot resolve user names on EdgeOS (`nsswitch.conf`: `compat`): run it with
  `--user= --group=` and let systemd drop privileges. Both daemons run as `nobody`.
- Under `--strict-order`, upstream dnsmasq sends no reply at all when its last server answers SERVFAIL or
  REFUSED (measured in the sandbox and on the router, 2026-12-12; absent from the list's archive since 2021;
  reported on dnsmasq-discuss, [2026q4/018677](https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2026q4/018677.html)).
  [findings](docs/findings/findings.md)
- Memory is not the limit (about 50 bytes per name: the blocker holds 1.2 million names in 55 MB); Unbound
  validates DNSSEC in 20 MB after four days in service (Debian stretch's 1.6.0, v0.1.x; measured 2026-12-15). The kit now builds a current static Unbound (1.26.3, OpenSSL 3.5 LTS
  built in; tested under qemu, not yet on the router). The router boots with the clock it saved at shutdown,
  or 2015-01-01 after a reset (corrected 2026-12-12: an earlier version said it always starts in 2015), which
  a validator must survive.

## Quick start (ER-6P, EdgeOS 3.0.1)

Read [docs/guide/deployment.md](docs/guide/deployment.md) first: it is a three-phase runbook, reversible until
`save`. In short: put the binary in `localdns/dist/` (from release [v0.1.1](https://github.com/liotier/edgerouter-adblocking-recursive-dns/releases/tag/v0.1.1), or `make binary`), copy `localdns/` to the
router, run `install/install.sh` (no effect on the LAN), check, benchmark, then point the router's dnsmasq at
the stack: three `options` lines (the two local servers and `no-resolv`) in place of its `name-server`
entries.

Other EdgeRouters and other Linux routers: [docs/guide/other-routers.md](docs/guide/other-routers.md).

## Building and testing (on a workstation)

```bash
make lint            # bash -n and ShellCheck on every script
make test            # updater and sanitizer test suites
make binary          # cross-build the blocker from the pinned, signed upstream commit
make check-binary    # the files in localdns/dist/ against their .sha256 files
make reproduce       # rebuild and fail if a committed checksum changes
```

## Licence

The repository's own work is in the public domain ([LICENSE](LICENSE), the Unlicense). Two exceptions follow
from other people's licences: the dnsmasq binary and its source archive (release assets) are GPL version 2 or
3, like dnsmasq, and so are the archived patches in `upstream/dnsmasq/archive/`; the static binary contains glibc
(LGPL 2.1 or later). See [docs/guide/building.md](docs/guide/building.md#licences).

## Acknowledgements

dnsmasq (Simon Kelley, and sppmasterspp for 9e457b1), Unbound (NLnet Labs), Debian's archive of old
releases, and the maintainers of the blocklists.
