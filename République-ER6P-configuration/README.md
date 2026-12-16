# République-ER6P-configuration

The configuration of one particular router, **kampala**: the owner's Ubiquiti EdgeRouter 6P, in
production since 2026-11-25. It is kept in this repository because it is where the project's ideas meet
a real network, and because a configuration under version control is a configuration that can be
diffed, reviewed and restored.

Everything else in the repository is generic. Everything in this directory is site-specific and
**public**: addresses, prefixes and the ISP's identification strings are deliberately published (the
owner's decision). **Credentials are not**: see the policy below.

## Layout

| Path | What |
|---|---|
| [`config/config.boot`](config/config.boot) | the saved configuration, sanitized (what the router boots with) |
| [`config/config.commands`](config/config.commands) | the same as `set` commands, generated from `config.boot` |
| [`config/version.txt`](config/version.txt) | firmware and model |
| [`NOTES.md`](NOTES.md) | what is not in the configuration: topology, ISP box settings, quirks, history, open issues |
| [`proposed-changes.md`](proposed-changes.md) | reviewed changes, as commands, with test and rollback, and what became of each |
| `tools/sanitize.sh` | removes credentials; refuses to output anything that still looks like one |
| `tools/test-sanitize.sh` | its tests (`make test`) |
| `tools/boot2commands.py` | `config.boot` to `set` commands, offline |
| `tools/pull-config.sh` | refresh `config/` from the router over SSH, through the sanitizer |

## Policy: no credentials, ever

- Never commit a router file that has not gone through `tools/sanitize.sh`. The raw backup tarball
  (`edgeos_*.tar.gz` from the GUI) is git-ignored by name; keep it in your password manager or vault,
  not in a clone of this repository.
- The sanitizer **deletes** credential nodes (password hashes, pre-shared keys, private keys, SNMP
  communities); it does not mask them. Consequence for a restore: a `config.boot` from here has an
  `admin` user without a password, and EdgeOS refuses to `commit` that ("user password must be
  specified"), which fails safe instead of locking you out with a fake hash.
- CI greps `config/` for crypt hashes and private-key nodes on every push.
- The GUI backup also contains `dhcpd.leases` (the household's devices) and `config/archive/` (earlier
  commits, with the password hash): neither belongs here.

## Refreshing

From a workstation that can SSH to the router:

```bash
République-ER6P-configuration/tools/pull-config.sh admin@192.168.1.1
```

It fetches the saved configuration and the running one, warns if they differ (a `commit` without `save`),
writes `config/` and shows `git diff --stat`. Review, then commit with a message that says **why** the
configuration changed. The script was written from commands used by hand; its first real run is untested.

## Restoring

On a factory-reset ER-6P (EdgeOS v3.0.1), connected to a workstation on `eth0` only (the default address
`192.168.1.1` would collide with a live router):

```
# copy config/config.boot to /config/ (scp), then on the router:
configure
load /config/config.boot
set system login user admin authentication plaintext-password 'NEW-PASSWORD'
compare
commit ; save
```

Lessons from doing this in November 2026 ([NOTES.md](NOTES.md), "History"): `load` replaces the whole
candidate configuration; `commit` is not `save`; a failed `commit` can still apply part of the
configuration; in configuration mode, operational commands need the `run` prefix.

## About the directory name

The accented name was the owner's choice. It works with git and on GitHub, but some tools mishandle
non-ASCII paths in a C locale: ShellCheck crashed on it in this repository's sandbox until `LC_ALL=C.UTF-8`
was set, and `git status` escapes it unless `git config core.quotepath off`. Use a UTF-8 locale when working here.
