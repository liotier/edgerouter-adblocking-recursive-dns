# Building the blocker binary

The repository ships `dist/dnsmasq-blocker-2.91r3-mips-static` (kept out of git history; attach it to a
release) and its checksum. You can rebuild it bit for bit, which is the way to check that the binary
corresponds to the sources and patches in this repository.

## What is built

dnsmasq 2.91 from the signed release tarball, with:

1. `dnsmasq/patches/0001-numeric-ids.patch`: `getpwnam`/`getgrnam` accept numeric strings, so a static
   glibc never consults NSS (the router's `passwd: compat` makes it abort otherwise; see
   [findings.md](findings.md), section 5). The default privilege-drop user and group become `65534`.
2. `dnsmasq/patches/0002-lookup-next-diff.patch`: the `lookup_domain()` fix
   ([dnsmasq-lookup-scan.md](dnsmasq-lookup-scan.md)).

Features compiled out (`-DNO_DBUS -DNO_DHCP -DNO_DHCP6 -DNO_TFTP -DNO_SCRIPT -DNO_AUTH -DNO_IPSET -DNO_NFTSET
-DNO_CONNTRACK -DNO_IDN -DNO_INOTIFY -DNO_UBUS`) make a 1.2 MB static binary that is only a forwarder with
`local=`, `server=` and `address=` support.

Target: **MIPS32 revision 2, big-endian, o32** (ELF flags `0x70001007`), as used by the Cavium Octeon
EdgeRouters (ER-6P; other Octeon models such as the ER-4/ER-8/ER-Pro are untested). It will not run on the
little-endian MediaTek models (ER-X family and the like).

## Build

On Debian or Ubuntu (tested on Ubuntu 24.04):

```sh
sudo apt-get install gcc-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu make patch gnupg curl
./dnsmasq/build-static.sh        # VER=2.91 REV=r3 by default
sha256sum -c dist/dnsmasq-blocker-2.91r3-mips-static.sha256
```

The script downloads the tarball and its detached signature, imports Simon Kelley's key, **checks that the
key's fingerprint is the pinned `D6EACBD6EE46B834248D111215CDDA6AE19135A2`** and that the signature is valid,
then patches, builds with `-static -O2 -mfp32`, strips and writes the binary and its `.sha256` into `dist/`.
Without network access: `TARBALL=... SIGNATURE=... KEYFILE=... ./dnsmasq/build-static.sh`.

**Obtaining the key.** The key was first downloaded by hand from `https://thekelleys.org.uk/srkgpg.txt`, the
same site as the tarball: that protects against tampering in transit, not against a compromised site, which
is why the script compares the full fingerprint with the pinned value (cross-check it against another
source before trusting it). The script's default key URL (`$BASE/../srkgpg.txt`, which curl normalises to
the same address) was **not exercised online**: the reproducibility builds ran offline with `TARBALL`,
`SIGNATURE` and `KEYFILE`. If the download fails, fetch the key by fingerprint from a keyserver, as Simon Kelley himself suggests in
https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2017q4/011808.html
(`gpg --keyserver keyring.debian.org --recv-keys E19135A2`, then `gpg --export -a E19135A2 > srkgpg.txt`) and
pass `KEYFILE`. The script compares the full fingerprint either way.

### Reproducibility

With these versions the build produced the **identical SHA-256** twice (the shipped binary and a rebuild
from the signed tarball):

| | |
|---|---|
| Host | Ubuntu 24.04.5 |
| gcc (cross) | 12.4.0 (Ubuntu 12.4.0-2ubuntu1~24.04), package `gcc-mips-linux-gnu` 4:12.2.0-4 |
| binutils | `binutils-mips-linux-gnu` 2.42-2ubuntu1cross5 |
| C library | `libc6-dev-mips-cross` 2.39-0ubuntu8cross2 |
| Source | `dnsmasq-2.91.tar.gz`, SHA-256 `2d26a048df452b3cfa7ba05efbbcdb19b12fe7a0388761eb5d00938624bd76c8` |
| Result | `dnsmasq-blocker-2.91r3-mips-static`, SHA-256 `594d89a86cf3e5ade8cdf93c8ccdcfc9d59dbeab9899f66e65250b40be680766`, 1,185,028 bytes |

A different toolchain version will probably give a different, equally valid binary: compare behaviour
(the tests below), not hashes, in that case.

## Check a binary

```sh
file dist/dnsmasq-blocker-2.91r3-mips-static      # ELF 32-bit MSB executable, MIPS, MIPS32 rel2, statically linked
./dist/dnsmasq-blocker-2.91r3-mips-static --version   # on the router
```

On any machine with `qemu-user` the cross binary runs: `qemu-mips ./dist/dnsmasq-blocker-2.91r3-mips-static --test`.
The installer on the router runs `--test --conf-file=/dev/null` before it starts anything.

## Behavioural checks

- `tests/test-updater.sh` (set `DNSMASQ_TEST_BIN=/usr/sbin/dnsmasq` to include the restart and rollback
  tests with a stand-in dnsmasq): the updater's failure handling.
- `dnsmasq/tests/equiv_test.py`: unpatched against patched dnsmasq, whole-reply comparison
  ([dnsmasq-lookup-scan.md](dnsmasq-lookup-scan.md)).
- `bench/`: timing on the target ([bench/README.md](../bench/README.md)).

## Rebasing the patch

`upstream/0001-Avoid-a-linear-scan-in-lookup_domain.patch` is a `git format-patch` file against the dnsmasq 2.93
tree (author is a placeholder: set it with `git commit --amend --reset-author` or edit the `From:` line before
submitting; it carries no `Signed-off-by`). To check it still applies to a newer tree:

```sh
git clone git://thekelleys.org.uk/dnsmasq.git && cd dnsmasq
git am /path/to/upstream/0001-Avoid-a-linear-scan-in-lookup_domain.patch
```

The 2.91 variant in `dnsmasq/patches/0002-lookup-next-diff.patch` has the same code; only a comment and
the diff context differ.
