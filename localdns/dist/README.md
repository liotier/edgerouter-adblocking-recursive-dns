# dist

Where the installer looks for the blocker binary (`install/install.sh`, default: the newest
`dnsmasq-*-mips-static` here, which must have its `.sha256` next to it).

The binary is **upstream dnsmasq, unmodified**, built from a signed upstream commit by
[`build/dnsmasq/build-static.sh`](../../build/dnsmasq/build-static.sh): static, 32-bit big-endian MIPS32r2
(o32), for the Octeon EdgeRouters. The pinned commit and the reason for it are in
[`build/dnsmasq/UPSTREAM`](../../build/dnsmasq/UPSTREAM).

| File | Tracked by git? | What |
|---|---|---|
| `dnsmasq-<version>-mips-static` | no (release asset) | the binary |
| `dnsmasq-<version>-mips-static.sha256` | yes | its SHA-256, in `sha256sum -c` format |
| `dnsmasq-<version>-source.tar.gz` | no (release asset) | the exact tree compiled: dnsmasq is GPL, so whoever distributes the binary also distributes this |
| `dnsmasq-<version>-source.tar.gz.sha256` | yes | its SHA-256 |

Current: `dnsmasq-2.93-62-g8c43e4d-mips-static`, published with its source archive in release
[v0.1.1](https://github.com/liotier/edgerouter-adblocking-recursive-dns/releases/tag/v0.1.1) (2026-12-12; the same file as in pre-release v0.1.0, whose kit is defective). The build
is reproducible: the same toolchain gives the same SHA-256 ([docs/guide/building.md](../../docs/guide/building.md);
reproduced again on the owner's workstation for v0.1.1).

The earlier binary, `dnsmasq-blocker-2.91r3-mips-static` (dnsmasq 2.91 with two local patches, measured on
the router on 2026-12-10), is superseded and not shipped: [upstream/dnsmasq/README.md](../../upstream/dnsmasq/README.md).
