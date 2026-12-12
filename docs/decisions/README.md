# Decision records

One file per decision that shaped the project: the context, the choice, its consequences, and what would
reopen it. They are short on purpose; the evidence lives in [../findings/](../findings/) and the story in
[../journal/](../journal/). A superseded decision stays, marked, with a pointer to what replaced it.

| # | Decision | Status |
|---|---|---|
| [0001](0001-resolve-on-the-router.md) | Resolve on the router, recursively, not on a LAN server or a public resolver | accepted |
| [0002](0002-edgeos-dnsmasq-stays-in-front.md) | The EdgeOS dnsmasq stays the front end; the stack plugs in as its upstreams | accepted |
| [0003](0003-separate-dnsmasq-blocker.md) | Block with a separate dnsmasq instance | accepted |
| [0004](0004-unbound-stretch-packages.md) | Unbound 1.6.0 from Debian stretch packages | superseded by 0009 (2026-12-12) |
| [0005](0005-upstream-dnsmasq-no-patches.md) | Build the blocker from a signed upstream commit, no local patches | accepted; supersedes the patched 2.91 build |
| [0006](0006-unprivileged-daemons.md) | Daemons unprivileged through systemd, not through patches | accepted |
| [0007](0007-systemd-timer.md) | Refresh the lists with a systemd timer | accepted |
| [0008](0008-no-fork.md) | No fork of dnsmasq: patches against pinned upstream, sent by mail | accepted |
| [0009](0009-static-unbound.md) | A current Unbound, built static from pinned release tarballs | accepted; supersedes 0004 |
