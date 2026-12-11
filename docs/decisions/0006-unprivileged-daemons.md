# 0006. Daemons unprivileged through systemd, not through patches

**Context.** The static dnsmasq cannot resolve user names on EdgeOS (static glibc, `passwd: compat`). The
first answer was a patch accepting numeric ids. Unbound, meanwhile, ran as root in the pilot
(`username: ""`).

**Decision.** systemd starts both daemons as `nobody`/`nogroup`. dnsmasq gets `--user= --group=` (both
empty: no lookup, no privilege change of its own); Unbound keeps `username: ""` and writes its pid file in a
systemd `RuntimeDirectory`, with `LimitNOFILE` raised by systemd.

**Consequences.** No patch; neither daemon holds root at any time. Checked: dnsmasq under qemu as uid 65534
with the router's NSS configuration; Unbound (1.19, the sandbox's) as uid 65534 with the template. Not
checked on the router. Both share `nobody`, which modern systemd flags: a compromise of one daemon can
reach the other's process. Next step if that matters: a dedicated user created at every boot by the hook
(`/etc/passwd` does not survive firmware upgrades; the daemons own no files, so a changing uid is harmless).
