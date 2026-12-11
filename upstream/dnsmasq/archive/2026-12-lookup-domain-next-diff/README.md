# Archive: the `next_diff` fix for `lookup_domain()` (2026-12-10), superseded

Kept as the record of what was found and how; **not used by any build**. Superseded by upstream commit
9e457b1 (2026-11-28), see [../../README.md](../../README.md).

| File | What |
|---|---|
| `0002-lookup-next-diff.patch` | the fix against dnsmasq 2.91, as built into the "2.91r3" binary measured on the router |
| `0001-Avoid-a-linear-scan-in-lookup_domain.patch` | the same fix as a `git format-patch` against 2.93, prepared for submission, never sent (placeholder author, no Signed-off-by) |
| `0001-numeric-ids.patch` | numeric `--user`/`--group` for a static glibc build; replaced by `--user= --group=` and systemd `User=` |
| `optional-lookup-stats.patch` | the instrumentation (counters in `lookup_domain()`) that produced the scan counts in docs/findings/findings.md, section 2 |
| `build-static-2.91r3.sh` | the build script of the 2.91r3 binary (signed release tarball + the two patches); SHA-256 of that binary: `594d89a86cf3e5ade8cdf93c8ccdcfc9d59dbeab9899f66e65250b40be680766` |
| `dnsmasq-lookup-scan.md` | the technical write-up meant to accompany the post |
| `dnsmasq-discuss-post.md` | the post drafted for dnsmasq-discuss; **do not send**: the fix is upstream |

Paths inside these files refer to the repository layout of the time (`dnsmasq/patches/`, `docs/findings.md`).
