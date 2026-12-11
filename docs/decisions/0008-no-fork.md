# 0008. No fork of dnsmasq

**Context.** The owner asked whether to fork dnsmasq into this repository or a dedicated GitHub
repository, to maintain the project's modifications. Upstream lives at `thekelleys.org.uk` (git over https
and `git://`), has no GitHub presence, and takes patches by mail on dnsmasq-discuss.

**Decision.** No fork. Local changes, when there are any, are patch files in `build/dnsmasq/patches/`
against the pinned upstream commit, each with a reason and a plan to send it upstream (`git format-patch`,
`git send-email`). Superseded patches go to `upstream/dnsmasq/archive/` with their evidence.

**Why.** A fork is a mirror to keep in sync and a second source of truth; with no pull requests upstream it
would show nothing a patch file does not. Today the decision is easy: there is no local patch at all (0005,
0006). A dedicated repository becomes worth it only if a series grows large enough that reviewers need a
branch to fetch; a branch in a personal repository can be created then, from the patch files.
