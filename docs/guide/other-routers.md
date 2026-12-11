# Other routers

The kit in `localdns/` was built and run on one EdgeRouter 6P. The design ([concepts.md](concepts.md)) is
not specific to it. This page says what changes elsewhere; nothing here was tested.

## First, identify the userland

On any Linux router:

```sh
uname -m                                  # the kernel: says little on EdgeOS (mips64 on a 32-bit userland)
dpkg --print-architecture 2>/dev/null     # Debian-based firmware: mips, mipsel, arm64, ...
od -An -tx1 -N20 /bin/sh                  # ELF header: byte 5 is 01 (32-bit) or 02 (64-bit),
                                          # byte 6 is 01 (little-endian) or 02 (big-endian)
cat /etc/nsswitch.conf                    # compat or files: matters for static binaries
dnsmasq --version | head -1               # the version decides whether you need a newer one
```

## Other EdgeRouters

| Model family | SoC | Userland | What changes |
|---|---|---|---|
| ER-4, ER-6P, ER-12 (EdgeOS 3.x, "e300") | Cavium Octeon III | 32-bit big-endian (`mips`) | Nothing expected: same firmware family as the ER-6P. Untested beyond the ER-6P. |
| ER-Lite, ER-PoE, ER-8, ER-Pro (Octeon, EdgeOS 2.x) | Cavium Octeon / Octeon II | probably `mips` | Check `dpkg --print-architecture`; RAM is 512 MB to 2 GB. The Unbound package set may differ (EdgeOS 2.x is also Debian 9). |
| ER-X, ER-X-SFP, ER-10X (MediaTek MT7621) | MIPS 1004Kc, 880 MHz | 32-bit **little-endian** (`mipsel`) | The binary does not run: rebuild with `CROSS=mipsel-linux-gnu` (untested; `-mfp32` may need to go). Pin the stretch `mipsel` Unbound packages instead of `mips` (`localdns/unbound/`). 256 MB of RAM: a 1.2 million name list (about 60 MB) fits on paper, but this project's ER-X ran out of memory with Traffic Analysis on, and was overwhelmed by Pi-hole-sized lists: start with a 300,000 to 500,000 name list (no TIF, or TIF medium). Keep `hwnat` enabled; on the ER-X it is what makes gigabit routing possible. |

EdgeOS-specific points that carry over: only `/config` survives a firmware upgrade (the boot hook in
`/config/scripts/post-config.d/` recreates the units); `commit` is not `save`; the dnsmasq that EdgeOS runs is
configured through `service dns forwarding` (raw lines with `options`).

## A generic Linux router (Debian, Ubuntu, Alpine, VyOS, ...)

Most of this project exists to work around an old, frozen firmware. On a maintained distribution:

- **Unbound** from the distribution, as a recursive validating resolver on a loopback port, with automatic
  trust-anchor tracking (`auto-trust-anchor-file`). Run it as its own user (packages do that).
- **dnsmasq with commit 9e457b1** (upstream master since 2026-11-29, or the first release after 2.93). With
  older versions, keep large `local=` lists under about 400,000 names or accept the per-query cost.
- **One dnsmasq or two.** If dnsmasq also serves DHCP on your router, put the blocklist in a **second**
  instance (as here): a list refresh then restarts only the blocker, and a malformed list cannot stop DHCP.
  If DHCP is done by something else, one instance with the list and Unbound as its only upstream is enough.
- **The updater** (`localdns/blocker/blocker-update.sh`) is plain bash, awk and curl; it needs only its paths
  (`LOCALDNS_HOME`) and the restart command (`RESTART_CMD`) adapted.
- **Systemd units** in `localdns/systemd/` work as templates; replace `@HOME@`, the binary path and the
  `LD_LIBRARY_PATH` line (not needed with distribution packages).

## OpenWrt

Not used here (the owner keeps EdgeOS), but most router users with large lists are on OpenWrt, and the
upstream fix came from that community ([openwrt/openwrt#27007](https://github.com/openwrt/openwrt/issues/27007)).
OpenWrt ships Unbound and `adblock`/`adblock-lean`/`simple-adblock` packages that do what the updater does;
the scaling problem was dnsmasq's, and is solved by a dnsmasq containing 9e457b1.
