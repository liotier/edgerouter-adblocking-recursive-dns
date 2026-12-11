# Releasing

A release carries the blocker binary, its checksum and its GPL source archive, all produced by
`build/dnsmasq/build-static.sh` (`make binary`). Releases are pre-releases until the binary has passed the
runbook's on-router checks ([guide/deployment.md](guide/deployment.md), phase A, steps 5 and 6).

Cloud Claude Code sessions cannot create releases (HTTP 403 from the session's GitHub gateway). The session
prepares; the owner publishes.

## 1. The session prepares

1. Build (`make binary`), `make check-binary`, and check that CI's `blocker-binary` job passed on the commit
   to release (it rebuilds the binary on GitHub and compares the checksum).
2. Write the release notes: status (pre-release or not, and why), the assets with their SHA-256, the upstream
   commit and its signing key, how to verify, licences. The notes of v0.1.0 are the model.
3. Hand the owner the three files and the notes, and the target (the branch, or a commit id).

## 2. The owner publishes

Get the files: from the session, or from the CI run (Actions, the run of the target commit, Artifacts,
`dnsmasq-mips-static`, a zip of the three files). Then check them:

```bash
sha256sum -c dnsmasq-*-mips-static.sha256
sha256sum dnsmasq-*-source.tar.gz        # compare with the notes
```

**On the web**: https://github.com/liotier/edgerouter-adblocking-recursive-dns/releases/new

1. "Choose a tag": type the new tag (e.g. `v0.1.0`), then "Create new tag ... on publish".
2. "Target": the branch (today `claude/blissful-fermat-vocoqs`, while work happens there).
3. Title and description: paste from the notes file.
4. Attach the three files (drag and drop): the binary, its `.sha256`, the source archive.
5. Tick "Set as a pre-release" unless the router checks have passed.
6. "Publish release".

**Or with `gh`** on a workstation logged in to GitHub, from the folder holding the files:

```bash
gh release create v0.1.0 --repo liotier/edgerouter-adblocking-recursive-dns --target claude/blissful-fermat-vocoqs --prerelease --title "TITLE" --notes-file release-notes-v0.1.0.md dnsmasq-*-mips-static dnsmasq-*-mips-static.sha256 dnsmasq-*-source.tar.gz
```

## 3. Afterwards

- A session can then read the release and download its assets to check the hashes (reading is allowed).
- Promote a pre-release once the router checks pass: `gh release edit v0.1.0 --repo liotier/edgerouter-adblocking-recursive-dns --prerelease=false`,
  or "Edit" on the release page and untick the box.
