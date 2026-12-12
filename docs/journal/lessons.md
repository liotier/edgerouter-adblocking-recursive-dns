# Lessons

What went wrong in this project, and the habit that would have prevented it. Most of the errors were the
AI assistant's; they are listed because the next assistant is likely to make the same ones. The owner caught
many of them by asking the obvious question.

## Check what is already known before building

- **Read upstream's master and the current mailing-list quarter before writing a fix.** The `lookup_domain()`
  scan had been reported and fixed upstream twelve days before we found it. We compared the release tarballs
  and wrote "unchanged in 2.93, the current release": true, and beside the point. Cost: a day of patching,
  building and drafting a post that was never needed. Habit: `git log <last-release>..master -- <file>` and the
  archive's thread index for the current quarter, before the first line of a patch.
- **Prefer configuration to patches.** The numeric-uid patch solved a problem that two empty options
  (`--user= --group=`) avoid. Reading the option parser would have shown it.

## Test where it will run

- **The build host is not the target.** A static binary passed in the sandbox (`nsswitch.conf`: `files`) and
  aborted on the router (`compat`). Reproduce the target's relevant configuration (here, with `qemu-user -L`
  and a fake `etc/`) before calling a test passed.
- **Do not scale benchmarks across architectures.** A 3.4 times CPU ratio applied to an x86 figure predicted
  0.6 ms on the router; the router measured 6.7 ms. Memory latency on the router's core does not scale like
  clock speed (inferred; an earlier version called the core "in-order", which is unverified).
- **A check that compares an output with a checksum the same run just wrote proves nothing.** The first CI
  "reproducibility" step did exactly that, and was green for a reason unrelated to reproducibility. Compare with
  a value fixed beforehand (a committed file), and make sure the check can fail.
- **Reproducible means across machines, not across directories.** Two builds on one host agreed; GitHub's runner
  produced a different source archive, because file modes followed the user's umask. Normalize what the build
  host leaks (modes, owners, times, order).
- **Test the binary you ship, through the path that runs it.** The unprivileged Unbound was tested with the
  sandbox's Unbound 1.19, and every installer test skipped the installer's own `unbound-checkconf` (a test hook
  meant for machines that cannot run MIPS code). The router's 1.6.0 rejected the configuration at the first
  install. The fix was a test that runs the shipped MIPS packages under qemu with the router's libraries, and
  a negative control: the test must fail on the faulty kit, and it does, with the router's exact message.
- **"Never overwrite the user's file" must not mean "keep a generated file forever".** The installer kept the
  faulty `unbound.conf` it had generated itself, so a corrected kit would have failed the same way. A file still
  identical to the previously shipped example was never edited: it follows the new version.
- **A test inherits its operator's environment; a service does not.** A `DRILL` variable left in root's shell
  by the pilot made the self-test fail on the router, while the same script under systemd, which starts
  services with an empty environment, worked. Run the scripts under test the way production runs them (here:
  `env -i` and systemd's `PATH`), and say which inherited variables were ignored.
- **Measure the cause, not the symptom.** Counters in the suspect function turned "the per-query cost grows
  with the list" into "this loop visits 34,521 entries for `www.google.com`". Then the fix was obvious.

## Facts, not plausibility

- **Do not assert vendor behaviour from another model.** `hwnat` is the ER-X's MediaTek mechanism; the ER-6P
  rejects it. "Carries over" was stated, not checked.
- **Do not tell a story where data is missing.** The ER-X's initial success (videos no longer stalling) was
  explained several ways, each confidently, none proven; the owner rightly said that nobody knew what had been
  fixed. Saying "unexplained" is an answer.
- **Know the semantics before promising a fallback.** "First server, then the next" in dnsmasq 2.85 means: the
  next one when the client retries, or on SERVFAIL for clients without EDNS. A DNS fallback that was never
  tested by stopping the first server is not a fallback.
- **An adjective can be an unsourced claim.** "In-order" (of the Octeon III core) was written once as part of an
  explanation, then copied into findings, the journal, the lessons, the upstream ledger and a mail draft, and
  never checked; Marvell's product brief does not say, press coverage suggests otherwise. Habit: a
  hardware property in an explanation needs a source or the word "inferred", like any figure.
- **The MTU and the MSS clamp must agree.** A WAN MTU of 1480 with an MSS clamp of 1452 (packets of
  1492) breaks forwarded TCP on full-size segments while everything small works.

## Production routers

- **`commit` is not `save`; a failed commit can apply half a file; `load` replaces everything.** Verify the
  saved file (`grep` in `/config/config.boot`), and prove persistence with a reboot.
- **Read the whole packet capture before proposing a workaround.** Two hacks (aliasing an old link-local
  address, proxy NDP) were proposed on a production router before the capture had been read to the end; the
  capture said what the box was looking for.
- **Design for the night the owner is away.** The owner rejected a configuration that would work until the ISP
  renumbered and then fail silently. Good: a fragile design that works today is a bug scheduled for later.
- **Never lose the way in.** The ER-X was lost to an unrecorded password. Keep the password in a manager, add an
  SSH key, and keep a sanitized copy of the configuration under version control.

## Working with a language model

- **Every claim the model makes about a system it cannot see is a hypothesis.** The useful pattern was: the
  model proposes a command, the owner runs it, the output decides. The useless one was: the model explains.
- **Environment noise spoils tests.** A workstation whose resolver had been replaced by Tailscale's MagicDNS
  gave misleading DNS results for an hour. Check `/etc/resolv.conf` of the test client first.
- **A tag holds the files as they were, defaults included.** The acceptance script's default tag was moved
  to v0.1.1 one commit after the v0.1.1 tag, so the tag's copy still defaulted to v0.1.0, and a command that
  fetched it from the tag without naming the tag fetched the defective kit (journal 05, fifth run). Habit:
  before giving a command that runs a tagged file, read that file at the tag; and make the release refuse
  what the tag would get wrong (`release.sh` now checks this default).
- **Reproducible means on another machine.** The static Unbound gave the same SHA-256 twice in the
  sandbox and a different one in CI, with the same toolchain: GitHub's runners have `flex`, which made
  Unbound's Makefile regenerate its parser (journal 06). Habit: count a build as reproducible only once a
  second, differently provisioned host (CI, the release container) has matched it, and pin or disable every
  host tool that a build may call opportunistically.
- **Ask for the output, not the summary.** Several conclusions were drawn from `grep`-filtered output that had
  removed the line that mattered.
- **A plain-text draft needs sending instructions.** The Tested-by mail was drafted as plain text and said
  "Plain text, no attachment", but nothing about how to get it there. Copied from GitHub's rendered page into
  Thunderbird, it lost its line breaks and table in the conversion to plain text, twice, in front of the whole
  list ([upstream/dnsmasq/tested-by-reply.md](../../upstream/dnsmasq/tested-by-reply.md)). Habit: with any
  text the owner will paste, say where to copy it from (the Raw view) and how to compose (plain text from the
  start).
