# Releasing

A release carries the blocker binary, the source archive it was compiled from (dnsmasq is GPL) and their
two `.sha256` files. Releases are pre-releases until the binary has passed the runbook's on-router checks
([guide/deployment.md](guide/deployment.md), phase A, steps 5 and 6).

Cloud Claude Code sessions cannot create releases (HTTP 403 from the session's GitHub gateway, even with an
admin token). A session prepares; the owner publishes from a workstation with
[`build/release.sh`](../build/release.sh).

## 1. Prepared in the repository (by a session)

1. The build pinned in `build/dnsmasq/UPSTREAM`, its checksums committed in `localdns/dist/` (`make binary`
   writes them), and CI green: its `make reproduce` step rebuilds on GitHub and fails if a checksum changes.
2. The notes in `docs/releases/<tag>.md`: first line `# <title>`, then the status (pre-release or not, and
   why), the assets with their SHA-256, the upstream commit and its signing key, how to verify, licences.
   [v0.1.1](releases/v0.1.1.md) is the model.
3. `tests/router-acceptance.sh` defaults to the new tag (`TAG=${TAG:-<tag>}`) in the commit to be tagged:
   the owner fetches the script from the tag, so its default is what runs. `release.sh` refuses otherwise.
   v0.1.1 was published without this (2026-12-12): its script defaults to v0.1.0.

## 2. Published from a workstation (by the owner)

Needs `git`, `gh` logged in to GitHub (`gh auth login`), and `docker` or `podman` usable without `sudo`.

```bash
curl -fsSLO https://raw.githubusercontent.com/liotier/edgerouter-adblocking-recursive-dns/claude/blissful-fermat-vocoqs/build/release.sh
less release.sh
DRY_RUN=1 bash release.sh <tag>
bash release.sh <tag>            # a pre-release; FINAL=1 bash release.sh <tag> for a full release
```

The build container prints "debconf: delaying package configuration, since apt-utils is not installed": the
minimal Ubuntu image lacks `apt-utils`, so debconf asks its (unanswered) questions at configuration time
instead of before unpacking. Harmless; the checksum comparison that follows is the proof.

What it does:
1. checks the prerequisites and that the release does not exist yet;
2. clones the branch into a temporary directory;
3. builds in a clean `ubuntu:24.04` container ([`build/container-build.sh`](../build/container-build.sh): the
   cross toolchain, then `build/dnsmasq/build-static.sh`, which verifies the upstream commit's signature);
4. **stops unless every committed checksum is reproduced**, file for file;
5. shows what it is about to publish and asks for confirmation (`DRY_RUN=1` stops before this, `YES=1` skips it);
6. creates the release at the cloned commit (a pre-release unless `FINAL=1`) with the four files;
7. downloads the published assets and checks them.

If step 4 fails, nothing is published: the toolchain versions it printed differ from those in
[guide/building.md](guide/building.md) (Ubuntu updated a cross package), or the source changed. Then a session
rebuilds, commits the new checksums with an explanation, and the release is attempted again.

## 3. Afterwards

- A session can read the release and download its assets to check them (reading is allowed).
- Test it on the router: [`tests/router-acceptance.sh`](../tests/router-acceptance.sh) (phase A of the
  runbook, automated: [guide/deployment.md](guide/deployment.md)). `TAG=<tag>` takes the kit from that tag
  (v0.1.0's commit is pinned in the script); `KIT_COMMIT=<commit>` tests the release's binary with a later kit.
- Promote a pre-release once the router checks pass (the script reports `ACCEPTED`, and again with
  `--check-only` after one unattended refresh):
  `gh release edit <tag> --repo liotier/edgerouter-adblocking-recursive-dns --prerelease=false`.

## 4. History

- **v0.1.0** (pre-release, 2026-12-11): the binary is good, the kit is not. Its first router install stopped at
  Unbound 1.6.0's configuration check ([journal 05](journal/05-first-router-install.md)). Not to be promoted;
  superseded by v0.1.1.
- **v0.1.1** (full release, published by the owner on 2026-12-12 at 11:36 UTC, tag on `78ff0c0`): the same
  binary, the corrected kit; notes in [releases/v0.1.1.md](releases/v0.1.1.md). The container build on the
  owner's workstation reproduced both checksums, and the published assets were checked after upload (by
  `release.sh`, and again from a session). Router checks before publication: a full acceptance run with the
  self-test (2026-12-11) and a `--check-only` after the first unattended refresh (2026-12-12,
  [journal 05](journal/05-first-router-install.md)); `localdns/` at the tag is identical to the kit the router
  runs (`83aa402`). Links in `README.md`, `docs/guide/deployment.md` and `localdns/dist/README.md` now point
  at v0.1.1, and `tests/router-acceptance.sh` defaults to it on the branch since `117f78a`, a commit after the
  tag: **the script at the tag defaults to v0.1.0**, so every command for v0.1.1 names `TAG=v0.1.1` (found on
  the router on 2026-12-12, [journal 05](journal/05-first-router-install.md), fifth run).
- The release's links point at the tag, so they keep working after the branch is tidied into `main`.
