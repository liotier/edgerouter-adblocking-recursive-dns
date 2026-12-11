# 04. Upstream had fixed it first (2026-12-11)

**The link.** The owner pointed at a dnsmasq-discuss message from October (a `--blocklist` option using hashes
and a Bloom filter). Reading the quarter's thread index found more: on 2026-11-28 another contributor had
reported the very same scan, on an ARMv8 router with 413,000 names, with a binary-search fix verified on half a
million differential cases, and Simon Kelley had committed it on 2026-11-29 (9e457b1, announced on the list the next day). Our finding was
twelve days late. The draft post was not sent.

**What followed from it.**

- The blocker is now upstream master at a pinned, signed commit, with no patch. Native comparison on the real
  list: upstream's fix and ours give identical replies and identical CPU; 2.93 is 37 times slower on the same
  test. The router benchmark of the new binary is the next step on the router.
- The numeric-id patch was not needed either: reading `option.c` showed that `--user= --group=` (empty) make
  dnsmasq skip user lookups altogether. Checked under qemu with the router's NSS configuration: the binary
  touches no NSS file. Privileges are now dropped by systemd, for Unbound too, which had run as root.
- Writing the runbook step that benchmarks the new binary exposed a regression the switch had introduced:
  the bench scripts started the binary as root without those options, which would have failed on the router.
- The build verifies the commit's signature and writes the exact source archive next to the binary (dnsmasq
  is GPL). It is reproducible; CI rebuilds it and compares checksums.

**The repository, reorganized** around the owner's three goals: the deployable kit (`localdns/`), the research
and its documentation (`docs/`: a guide for users, findings with their method, this journal, decision
records), the upstream ledger (`upstream/`), and the owner's own router configuration, sanitized
(`République-ER6P-configuration/`). The owner asked whether to fork dnsmasq: no (decision 0008), and today
there is nothing to fork for.

**Review findings on the owner's configuration,** none applied: no IPv4 forward filter on the WAN ports;
the dormant direct-to-ONT port without any forward filter (whether plugging the ONT into it would expose
the LAN depends on what the ISP routes to it: inferred, untested);
DHCPv6 replies dropped by the router's own filter; the web interface's legacy ciphers; no SSH key (the ER-X was
lost to a forgotten password); and a clock that starts in 2015, which a validating resolver cannot ignore.

**Later the same day: releasing.** The session could not create the release (HTTP 403 from its GitHub
gateway, despite an admin token), so the owner publishes from a workstation with `build/release.sh`, which
builds in a clean container and refuses to publish unless the committed checksums are reproduced. Writing it
exposed two defects in the previous hour's work: CI's "same bytes" step compared the binary with a checksum the
build had just rewritten (it could not fail; the binary had in fact been reproduced, as hashing the CI
artifact showed), and the source archive's file modes depended on the build user's umask (GitHub's runner
produced a different archive). Modes are now normalized, the archive has a tracked checksum, CI runs
`make reproduce`, and a full dry run of the release script passed in the sandbox.

**Then: the router acceptance test.** The owner published v0.1.0 as a pre-release; the session downloaded the
four assets and found them identical to the committed checksums. Phase A of the runbook became one script,
`tests/router-acceptance.sh`, which verifies the release against the commit it was built from (GitHub writes
the commit into the archive's header), installs, and checks; it also benchmarks the stock EdgeOS dnsmasq on
the same list, so that both columns of the tested-by draft come from one run. Tested in the sandbox: the
download and verification against the real release, and every later phase against a fake install (no
systemd there, so those checks fail as expected; the point was that no phase stops on a shell error). Not
yet run on the router.
