# Building the binaries

The blocker is **upstream dnsmasq, unmodified**, cross-compiled statically for the Octeon EdgeRouters. You
can rebuild it bit for bit, which is how you check that the binary in a release corresponds to the source.
Unbound is built the same way since 2026-12-12: [Unbound](#unbound), at the end.

## What is built

- **Source**: upstream git, a pinned commit ([`build/dnsmasq/UPSTREAM`](../../build/dnsmasq/UPSTREAM)), whose
  OpenPGP signature is verified against Simon Kelley's key (full fingerprint pinned:
  `D6EACBD6EE46B834248D111215CDDA6AE19135A2`). Upstream signs every commit; release tags are not signed.
  Today: `8c43e4da4c92`, "2.93-62-g8c43e4d" (2026-12-06), chosen because it contains the `lookup_domain()`
  fix (9e457b1) and the post-2.93 security fixes ([upstream/dnsmasq/README.md](../../upstream/dnsmasq/README.md)).
- **Patches**: none ([`build/dnsmasq/patches/README.md`](../../build/dnsmasq/patches/README.md)). The script
  would apply any `*.patch` there and mark the version `+localN`.
- **Features**: a DNS forwarder only (`-DNO_DBUS -DNO_DHCP -DNO_DHCP6 -DNO_TFTP -DNO_SCRIPT -DNO_AUTH
  -DNO_IPSET -DNO_NFTSET -DNO_CONNTRACK -DNO_IDN -DNO_INOTIFY -DNO_UBUS`), `-O2 -mfp32 -static`, stripped:
  about 1.2 MB.
- **Target**: MIPS32 release 2, big-endian, o32 (ELF flags `0x70001007`, identical to the router's own
  binaries). The ER-6P is the only router it ran on. It cannot run on the little-endian MediaTek models
  (ER-X family): see [other-routers.md](other-routers.md).

## Build

On Debian or Ubuntu (tested on Ubuntu 24.04):

```bash
sudo apt-get install git gnupg curl make gcc-mips-linux-gnu libc6-dev-mips-cross binutils-mips-linux-gnu
build/dnsmasq/build-static.sh          # or: make binary
make check-binary
```

Output in `localdns/dist/`:

| File | |
|---|---|
| `dnsmasq-2.93-62-g8c43e4d-mips-static` | the binary (git-ignored: a release asset) |
| `dnsmasq-2.93-62-g8c43e4d-mips-static.sha256` | its checksum (tracked) |
| `dnsmasq-2.93-62-g8c43e4d-source.tar.gz` | the exact tree that was compiled (git-ignored: a release asset) |
| `dnsmasq-2.93-62-g8c43e4d-source.tar.gz.sha256` | its checksum (tracked) |

Offline: `GIT_DIR_CACHE=/path/to/a/clone KEYFILE=/path/to/srkgpg.txt build/dnsmasq/build-static.sh`. Another
commit: `DNSMASQ_COMMIT=<40 hex digits>` (it must be signed by the pinned key). A native build, to run the
tests on the build host: `CROSS= CFLAGS_EXTRA= build/dnsmasq/build-static.sh`.

**The key.** The script downloads `https://thekelleys.org.uk/srkgpg.txt`, from the same site as the source:
that protects against tampering in transit, not against a compromised site, which is why it compares the
full fingerprint with the pinned value. Cross-check that fingerprint against another source before trusting
it, for instance a keyserver: `gpg --keyserver keyring.debian.org --recv-keys E19135A2`, as Simon Kelley
suggests in https://lists.thekelleys.org.uk/pipermail/dnsmasq-discuss/2017q4/011808.html.

## Reproducibility

Two builds in separate directories on 2026-12-11 produced identical bytes:

| | |
|---|---|
| Host | Ubuntu 24.04.5 |
| gcc (cross) | `gcc-mips-linux-gnu` 4:12.2.0-4 (gcc 12.4.0) |
| C library | `libc6-dev-mips-cross` 2.39 |
| Commit | `8c43e4da4c92fab144c04d9805d76cd95bc18fab` |
| Binary | SHA-256 `e78c4119680011b980bad0d8937fb50798f5752950c334623aaca89e02082ea7` |
| Source archive | SHA-256 `03a453d0d7c294f654f7ce17229b0209fa23020c2b2159c82a631927a7088a0b` (modes normalized since 2026-12-11) |

GitHub's `ubuntu-24.04` runner gave the same binary on 2026-12-11 (checked by downloading the CI artifact of
run 48770650158 and hashing it). The source archive did **not** match at first: `git archive` writes modes 664
and 775, and extraction keeps them for root but applies the umask for other users, so the archive's modes
depended on who built it. The script now normalizes modes (`tar --mode=u+rwX,go+rX,go-w`). Since then CI runs
`make reproduce`, which rebuilds and fails if any tracked `.sha256` in `localdns/dist/` changes (the earlier
CI step compared the binary with a checksum the build had just rewritten, which could not fail). A different
toolchain gives a different, equally valid binary: compare behaviour (the tests below), not hashes.

## Static glibc and NSS

A static glibc cannot load the router's NSS modules (`/etc/nsswitch.conf`: `passwd: compat`), so any user
or group **name** lookup inside the binary fails. The unit therefore starts dnsmasq as `nobody` (systemd
resolves the name, with the router's own libraries) and passes `--user= --group=`, which makes dnsmasq skip
the lookups entirely. Do not remove those two options. Details and the check under qemu:
[findings.md, section 7](../findings/findings.md#7-upstream-had-fixed-it-first-2026-12-11).

## Licences

dnsmasq is GPL version 2 or 3: whoever distributes the binary must also make the corresponding source
available, which is why the source archive is produced next to it and belongs in the same release. The
binary also contains a statically linked glibc (LGPL 2.1 or later), whose terms for static linking ask that
users can relink the program against a modified library; the build script and the distribution's glibc
source package are what allow that. A musl-based build would remove that question (and the NSS one);
it has not been tried.

## Checks

- `make check-binary`: the files against their checksums; `make reproduce`: rebuild and compare with the committed checksums.
- `file localdns/dist/dnsmasq-*-mips-static`: "ELF 32-bit MSB executable, MIPS, MIPS32 rel2, statically linked".
- Under qemu-user, unprivileged, the way the router runs it (as in CI):
  `sudo setpriv --reuid=65534 --regid=65534 --clear-groups qemu-mips ./dnsmasq-...-mips-static -k --user= --group= --pid-file= --port=5399 --listen-address=127.0.0.1 --no-resolv --conf-file=blk.conf`
- `build/dnsmasq/tests/equiv_test.py conf binA binB [extra.conf]`: whole-reply comparison of two native
  builds on the same list (used to compare 2.93, our archived patch, and master).
- `bench/`: timing on the target ([bench/README.md](../../bench/README.md)).

## Unbound

`make unbound` (or `build/unbound/build-static.sh`) writes `localdns/dist/unbound-<version>-mips-static.tar.gz`
and its `.sha256`: `bin/unbound`, `bin/unbound-checkconf` and `bin/drill` (the router has no `dig`), static,
stripped, about 7 MB each, the licences, and a `VERSIONS` file. Same toolchain and target as the blocker, plus
`perl` and `xz-utils`. About 90 s on four cores.

- **Sources**: release tarballs pinned by SHA-256 in [`build/unbound/UPSTREAM`](../../build/unbound/UPSTREAM):
  Unbound 1.26.3 (2026-12-09), ldns 1.9.2 (for drill), OpenSSL 3.5.10 (3.5 is the LTS branch, supported until
  2030-04-08: [release strategy](https://openssl-library.org/policies/releasestrat/)), expat 2.11.0. Each pin
  was set after checking the tarball's OpenPGP signature, and the signing keys against the projects' own
  pages where they publish them; the file says which. No patches.
- **Choices**: Unbound's built-in event loop (no libevent), no Python, DNSCrypt, DNS over HTTPS or QUIC,
  systemd notification or GOST (DNSSEC algorithm 12, deprecated by RFC 8624: such zones validate as
  insecure). OpenSSL without engines, modules, dynamic loading or command-line tool, and with an
  `OPENSSLDIR` that does not exist on the router, so the router's own OpenSSL 1.1 configuration is never read.
- **The built-in event loop** uses `select()`, which handles at most 1024 descriptors: the shipped
  configuration therefore has `num-threads: 1` (with two threads, Unbound warns at each start and cuts its
  outgoing ports to 477: seen under qemu).
- **libatomic**: OpenSSL 3 uses 64-bit atomic operations, which 32-bit MIPS gets from GCC's libatomic; the
  configure scripts put the libraries in an order where a static link misses them, so the script adds
  libatomic's objects to `libcrypto.a` (allowed by the GCC Runtime Library Exception).
- **Reproducibility**: `unbound -V` prints the configure line, and OpenSSL records its directories, so the
  build directory is fixed (`/tmp/localdns-unbound-build`) and `SOURCE_DATE_EPOCH` is Unbound's release
  day. The configuration parser is the one shipped in Unbound's tarball (`make LEX=: YACC=:`): otherwise a
  host with `flex` installed regenerates it and the binary differs (found when CI did not reproduce the
  first build, 2026-12-12). CI rebuilds and compares.
- **Static glibc**: the link warns about `getpwnam`, `getaddrinfo` and others, which would need NSS modules
  at run time. The configuration avoids them (`username: ""`, numeric addresses only); the qemu test
  ([`tests/test-unbound-qemu.sh`](../../tests/test-unbound-qemu.sh)) runs Unbound as `nobody` in an emulated
  root that holds the router's `compat` NSS configuration and no library at all.
- **Licences**: BSD (Unbound, ldns), Apache-2.0 (OpenSSL), MIT (expat): no source archive is required; the
  texts travel in the tarball. The glibc note above applies here as well.
- **Untested here**: recursion and DNSSEC validation against the Internet (the build sandbox allows no
  outbound DNS); that is the router's acceptance run.
