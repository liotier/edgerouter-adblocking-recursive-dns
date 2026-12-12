# localdns: the deployable kit

Everything that goes onto the router, and nothing else: copy this directory (with the blocker binary in
`dist/`) to the router and run `install/install.sh`. The runbook is
[docs/guide/deployment.md](../docs/guide/deployment.md).

| Path | What |
|---|---|
| `install/` | `install.sh` (idempotent; never touches the EdgeOS configuration or your edited files), `uninstall.sh`, the boot hook and wrapper templates |
| `blocker/` | `blocker-update.sh` (the fail-safe list updater) and the example configuration (`sources.conf.example`: the blocklist URLs) |
| `bin/` | `localdns-selftest.sh`, `localdns-status.sh` |
| `systemd/` | unit and timer templates (`@HOME@` is the install root, by default `/config/user-data/localdns`) |
| `unbound/` | `unbound.conf.in` (the binaries come from `dist/unbound-*-mips-static.tar.gz`, built by `build/unbound/`) |
| `dist/` | the blocker binary (release asset) and its checksum: [dist/README.md](dist/README.md) |

Installed layout on the router, and day-to-day use: [docs/guide/operations.md](../docs/guide/operations.md).
