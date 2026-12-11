# Local patches to upstream dnsmasq

**None.** `build-static.sh` applies every `*.patch` in this directory, in name order, and marks the version
`+localN`, but the blocker is built from unmodified upstream today:

- the `lookup_domain()` scan this project measured and patched was fixed upstream by commit 9e457b1
  (2026-11-28) before the patch was sent;
- the numeric-uid patch for static glibc was replaced by configuration (`--user= --group=` with systemd's
  `User=nobody`).

Both are archived, with the evidence, in [`upstream/dnsmasq/archive/`](../../../upstream/dnsmasq/archive/).
Add a patch here only with a reason in this file and a plan to send it upstream.
