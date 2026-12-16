# 0006. Daemons unprivileged through systemd, not through patches

**Context.** The static dnsmasq cannot resolve user names on EdgeOS (static glibc, `passwd: compat`). The
first answer was a patch accepting numeric ids. Unbound, meanwhile, ran as root in the pilot
(`username: ""`).

**Decision.** systemd starts both daemons as `nobody`/`nogroup`. dnsmasq gets `--user= --group=` (both
empty: no lookup, no privilege change of its own); Unbound keeps `username: ""`, writes no pid file
(`pidfile: ""`; systemd tracks the process), and gets `LimitNOFILE` raised by systemd.

*Corrected on 2026-12-11.* The first version of this decision put Unbound's pid file in a systemd
`RuntimeDirectory`. That directory exists only while the unit runs, and Unbound 1.6.0's `unbound-checkconf`
refuses a pid file whose directory is missing: the installer's check, which runs before any unit starts, stopped
the first router install. No pid file is simpler, and nothing used it.

**Consequences.** No patch; neither daemon holds root at any time. Checked: dnsmasq under qemu as uid 65534
with the router's NSS configuration; the shipped Unbound 1.6.0 (MIPS) under qemu with the router's stretch
libraries, as uid 65534, with the generated configuration and the unit's own command lines
(`tests/test-unbound-qemu.sh`, in CI). On the router, both have run as `nobody` since 2026-12-11 (v0.1.1, with
Unbound 1.6.0; [journal 05](../journal/05-first-router-install.md)); the static Unbound 1.26.3 has not yet
run there. (Updated 2026-12-16: this said "not yet checked on the router".) Both share `nobody`, which modern
systemd flags: a compromise of one daemon can reach the other's process. Next step if that matters: a dedicated user created at every boot by the hook
(`/etc/passwd` does not survive firmware upgrades; the daemons own no files, so a changing uid is harmless).
