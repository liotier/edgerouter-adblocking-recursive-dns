# edgerouter-adblocking-recursive-dns

A **recursive, DNSSEC-validating resolver with network-wide ad and tracker blocking, running on the
router itself**: Unbound for recursion, a small static dnsmasq for a million-entry blocklist, and the
router's own dnsmasq left in charge of DHCP and local names. If every other host on the LAN is down, and
every public resolver and every blocklist server is unreachable, the LAN still resolves.

Built for the **Ubiquiti EdgeRouter 6P** (EdgeOS 3.0.1). It is a **"friendly user" release**: the pieces were run and measured on one router; the deployment kit
was tested in a sandbox; the complete stack had not yet been wired into a production router when this was
written. Read [docs/deployment.md](docs/deployment.md) before touching a production
router, and keep the rollback in mind: everything is reversible until you `save`.

## Why

- A DNS ad blocker usually lives on another machine (Pi-hole on a Raspberry Pi, a NAS, a container). When it
  is down, so is the Internet for the whole LAN. The router is the one box that must be up anyway.
- Public resolvers can be withdrawn or blocked for a country; recursing from the router depends on no one.
- A million-entry blocklist in the router's stock dnsmasq costs **6.7 ms of CPU per query** on a 1 GHz core
  because of a linear scan in `lookup_domain()`. A 40-line patch brings that to **0.2 ms at any list size**
  (findings: [docs/findings.md](docs/findings.md); the upstream write-up: [docs/dnsmasq-lookup-scan.md](docs/dnsmasq-lookup-scan.md)).

## What you get

```
LAN clients -> EdgeOS dnsmasq :53 (unchanged: DHCP, local names, cache)
                  |-> 1st: blocker 127.0.0.1:5301  (dnsmasq 2.91, patched, static; NXDOMAIN for listed names)
                  |          \-> Unbound 127.0.0.1:5335 (+ optional public fallbacks)
                  \-> 2nd: Unbound 127.0.0.1:5335  (used when the blocker gives no usable answer)
```

- **Blocklist URLs in a file** you edit: `etc/sources.conf` (never overwritten by the installer).
- **Daily refresh** by a systemd timer, built to fail safe: a dead or truncated source keeps its last good
  copy; a list that changes size implausibly, or that `dnsmasq --test` rejects, is refused; a failed restart
  rolls back. A failed update never costs you DNS ([docs/operations.md](docs/operations.md)).
- **Installer, self-test and status scripts**, an uninstaller, a boot hook that survives firmware upgrades.
- **The patches, the build script, the benchmark scripts and the tests**, with the findings and how they were
  collected, so that the result can be checked or reused.

Memory on the router: about 60 MB for the blocker with 1.17 million entries, about 12 MB for Unbound; the
router has about 840 MB available.

## Quick start

On the router (ER-6P, EdgeOS 3.0.1; root):

```sh
# copy this directory to /config/user-data/, with dist/dnsmasq-blocker-2.91r3-mips-static and its .sha256 (see dist/README.md)
cd /config/user-data/edgerouter-adblocking-recursive-dns
./install/install.sh                 # installs and starts the stack on loopback; no effect on the LAN yet
vi /config/user-data/localdns/etc/sources.conf       # optional: your blocklists
/config/user-data/localdns/bin/localdns-selftest.sh  # all PASS once the first list has been built (~4 minutes)
```

Then wire the router's dnsmasq to it (two `set service dns forwarding options` lines, `commit`, soak, then
`save`): [docs/deployment.md](docs/deployment.md), phase B. The installer never changes the EdgeOS
configuration.

## Repository layout

| Path | Contents |
|---|---|
| `install/` | `install.sh`, `uninstall.sh`, boot hook and wrapper templates |
| `blocker/` | `blocker-update.sh` (the updater) and the example configuration files |
| `bin/` | `localdns-selftest.sh`, `localdns-status.sh` |
| `systemd/` | unit and timer templates |
| `unbound/` | `unbound.conf.in`, pinned package hashes (`SHA256SUMS`) and URLs (`debs.urls`) |
| `dnsmasq/` | `build-static.sh`, `patches/`, `tests/` (equivalence test) |
| `upstream/` | the `lookup_domain()` fix as a `git format-patch` against dnsmasq 2.93, for submission |
| `bench/` | the measurement scripts ([bench/README.md](bench/README.md)) |
| `tests/` | `test-updater.sh`, the updater's test suite (synthetic lists served locally) |
| `dist/` | the built binary (release asset, not in git) and its checksum |
| `docs/` | findings, methodology, architecture, deployment, operations, blocklists, building, the draft post for dnsmasq-discuss |

## Documentation

1. [docs/findings.md](docs/findings.md): what was measured and found, with the evidence.
2. [docs/methodology.md](docs/methodology.md): how, and where the evidence is weak.
3. [docs/architecture.md](docs/architecture.md): the design, the alternatives that were considered.
4. [docs/deployment.md](docs/deployment.md): install, wiring, soak, rollback.
5. [docs/operations.md](docs/operations.md): daily use, failure modes, things that need attention (root key
   rollover, firmware upgrades, clock at boot).
6. [docs/blocklists.md](docs/blocklists.md): the shipped lists, formats, open choices, a replay recipe.
7. [docs/building.md](docs/building.md): rebuilding the binary bit for bit.
8. [docs/dnsmasq-lookup-scan.md](docs/dnsmasq-lookup-scan.md) and [docs/dnsmasq-discuss-post.md](docs/dnsmasq-discuss-post.md):
   the upstream material (a draft, not sent).

## Scope and limits

- **Tested on one ER-6P** (Cavium Octeon III, big-endian MIPS). The ER-X family and other little-endian
  models cannot run the binary; other Octeon models (ER-4, ER-8, ER-Pro) are untested.
- **LAN-only threat model.** Security patching of Unbound 1.6.0 (a Debian stretch package) is not tracked; the root
  trust anchor is pinned and needs a manual step at a root key rollover. Do not expose the router's resolver to
  the Internet: the stack itself listens on loopback only, and the EdgeOS dnsmasq listens where
  `service dns forwarding listen-on` says; the WAN firewall rules are yours.
- Clients with their own DNS settings (DNS over HTTPS, private DNS on phones) bypass all of this.
- Blocking is by NXDOMAIN, at domain granularity (a blocked name blocks its subdomains).
- Not tested: the installer on a router other than the author's; the systemd units under a real PID 1 beyond
  `systemd-analyze verify`; the CI workflow; MIPS execution of Unbound in the sandbox.

## Licence

No licence has been chosen yet; the owner decides before the first public release. The dnsmasq patches are
derived from dnsmasq and are therefore under dnsmasq's licence (GPL version 2 or version 3). The scripts,
templates and documentation are original to this repository.

## Acknowledgements

dnsmasq (Simon Kelley), Unbound (NLnet Labs), the maintainers of the blocklists, and Leonid Evdokimov's work
and messages on dnsmasq-discuss on the same scaling problem, which this repository links to and does not
duplicate.
