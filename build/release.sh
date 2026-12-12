#!/bin/bash
# release.sh - publish a release of the blocker binary from a workstation (cloud sessions cannot create
# GitHub releases). Clones the repository, builds the binary in a clean Ubuntu 24.04 container, refuses to go
# on unless the result reproduces the checksums committed in localdns/dist/, then creates the release with the
# binary, the source archive and their checksums, and checks the published assets.
#
#   bash release.sh [TAG] [BRANCH]       defaults: v0.1.0  claude/blissful-fermat-vocoqs
#   DRY_RUN=1 bash release.sh            everything except the publication
#   FINAL=1   bash release.sh            a full release instead of a pre-release
#   YES=1     bash release.sh            no confirmation prompt
#   KEEP=1    bash release.sh            keep the work directory
#   ENGINE=podman bash release.sh        container engine (default: docker, else podman)
#   ENGINE_ARGS="-v /path/ca.crt:/usr/local/share/ca-certificates/extra.crt:ro" bash release.sh
#                                        extra "run" options, e.g. the CA of a TLS-inspecting proxy
#
# Needs: git, gh (logged in: gh auth login), docker or podman usable by you, sha256sum, tar, cmp; Internet
# (GitHub, Docker Hub, the Ubuntu archive, thekelleys.org.uk). The release notes are docs/releases/<TAG>.md:
# first line "# <title>", then the body.
set -euo pipefail
REPO=liotier/edgerouter-adblocking-recursive-dns
TAG=${1:-v0.1.0}
BRANCH=${2:-claude/blissful-fermat-vocoqs}
IMAGE=${IMAGE:-ubuntu:24.04}
say() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---- 0. prerequisites
for c in git gh sha256sum tar cmp; do command -v "$c" >/dev/null 2>&1 || die "missing command: $c"; done
ENGINE=${ENGINE:-$(command -v docker || command -v podman || true)}
[ -n "$ENGINE" ] || die "need docker or podman"
"$ENGINE" info >/dev/null 2>&1 || die "$ENGINE is installed but not usable by $(id -un) (daemon stopped? not in the docker group?)"
gh auth status >/dev/null 2>&1 || die "gh is not logged in to GitHub: run gh auth login"
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then die "release $TAG already exists"; fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/edgerouter-release.XXXXXX")
if [ "${KEEP:-0}" = 1 ]; then say "work directory kept: $WORK"; else trap 'rm -rf "$WORK"' EXIT; fi

# ---- 1. clone
say "cloning $REPO, branch $BRANCH"
git clone -q --branch "$BRANCH" "https://github.com/$REPO.git" "$WORK/repo"
COMMIT=$(git -C "$WORK/repo" rev-parse HEAD)
NOTES=$WORK/repo/docs/releases/$TAG.md
[ -f "$NOTES" ] || die "no release notes for $TAG in the repository (docs/releases/$TAG.md)"
TITLE=$(sed -n '1s/^# //p' "$NOTES"); [ -n "$TITLE" ] || die "$NOTES must start with '# <title>'"
tail -n +2 "$NOTES" | sed '1{/^$/d}' > "$WORK/notes-body.md"
# The owner fetches the acceptance script from the tag, so its default must be this tag (v0.1.1's was v0.1.0)
grep -qxF "TAG=\${TAG:-$TAG}" "$WORK/repo/tests/router-acceptance.sh" \
  || die "tests/router-acceptance.sh does not default to $TAG (TAG=\${TAG:-$TAG}): fix it in the commit to be tagged"
say "commit $COMMIT"

# ---- 2. build in a clean container (repository mounted read-only; outputs come back as a tar stream)
say "building in a clean $IMAGE container with $ENGINE (a few minutes)"
mkdir "$WORK/out"
read -r -a EXTRA_ARGS <<< "${ENGINE_ARGS:-}"
"$ENGINE" run --rm "${EXTRA_ARGS[@]}" -v "$WORK/repo:/src:ro" "$IMAGE" bash /src/build/container-build.sh | tar -C "$WORK/out" -xf -

# ---- 3. the build must reproduce the committed checksums, file for file
shopt -s nullglob
committed=("$WORK/repo/localdns/dist/"dnsmasq-*.sha256)
[ ${#committed[@]} -ge 2 ] || die "expected the binary's and the source archive's .sha256 in localdns/dist/"
for f in "${committed[@]}"; do
  b=$(basename "$f")
  [ -f "$WORK/out/$b" ] || die "the build did not produce $b"
  cmp -s "$f" "$WORK/out/$b" || die "NOT REPRODUCED: $b
  committed: $(cat "$f")
  built:     $(cat "$WORK/out/$b")
Nothing was published. Compare the toolchain versions printed above with docs/guide/building.md."
done
built=("$WORK/out/"dnsmasq-*.sha256)
[ ${#built[@]} -eq ${#committed[@]} ] || die "the build produced files that are not in localdns/dist/: $(ls "$WORK/out")"
( cd "$WORK/out" && sha256sum -c dnsmasq-*.sha256 ) || die "the built files do not match their own checksums"
ASSETS=()
for f in "${built[@]}"; do ASSETS+=("${f%.sha256}" "$f"); done
say "reproduced: every committed checksum matches the build"

# ---- 4. publish
KIND=pre-release; PRE=(--prerelease); [ "${FINAL:-0}" = 1 ] && { KIND="full release"; PRE=(); }
echo
echo "About to create the $KIND $TAG of $REPO"
echo "  title:  $TITLE"
echo "  target: $COMMIT ($BRANCH)"
echo "  assets: $(for a in "${ASSETS[@]}"; do printf '%s ' "$(basename "$a")"; done)"
if [ "${DRY_RUN:-0}" = 1 ]; then say "DRY_RUN=1: stopping before the publication"; exit 0; fi
if [ "${YES:-0}" != 1 ]; then
  read -r -p "Publish? [y/N] " answer
  case "$answer" in y|Y|yes) ;; *) die "not published" ;; esac
fi
gh release create "$TAG" --repo "$REPO" --target "$COMMIT" "${PRE[@]}" --title "$TITLE" \
  --notes-file "$WORK/notes-body.md" "${ASSETS[@]}"

# ---- 5. check what GitHub serves
say "downloading the published assets to check them"
mkdir "$WORK/check"
gh release download "$TAG" --repo "$REPO" -D "$WORK/check"
( cd "$WORK/check" && sha256sum -c dnsmasq-*.sha256 ) || die "the published assets do not match their checksums"
gh release view "$TAG" --repo "$REPO" --json url,isPrerelease --jq '"published: \(.url) (pre-release: \(.isPrerelease))"'
