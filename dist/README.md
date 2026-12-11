# dist

The cross-built static blocker binary and its checksum:

- `dnsmasq-blocker-2.91r3-mips-static`: dnsmasq 2.91 with the two patches of `dnsmasq/patches/`, 32-bit
  big-endian MIPS32r2, statically linked, stripped, 1,185,028 bytes. **Not tracked by git** (see
  `.gitignore`): attach it to a GitHub release, or build it with `dnsmasq/build-static.sh`
  ([docs/building.md](../docs/building.md)).
- `dnsmasq-blocker-2.91r3-mips-static.sha256`: its SHA-256, tracked, in `sha256sum -c` format.

`install/install.sh --binary FILE` takes the binary from here or from any path, and refuses it if its hash
differs from the `.sha256` file next to it.
