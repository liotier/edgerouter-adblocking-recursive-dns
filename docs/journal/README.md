# Journal

How this project actually went: in order, with the dead ends, the wrong turns and the corrections. Written
for the curious, and for the next language model that picks up the work, which will be tempted to repeat
the same mistakes. The results, without the story, are in [../findings/](../findings/) and the choices in
[../decisions/](../decisions/).

The work was done as a conversation between the owner, who ran every command on the production router and
pasted the output back, and an AI assistant (first ChatGPT, then Claude in a chat, then Claude Code on this
repository), which proposed commands, read the outputs and built and tested things in a sandbox. Nothing
ran on the router without the owner typing it.

| Entry | Period | What |
|---|---|---|
| [01](01-erx-behind-the-isp-box.md) | 2026-01 to 02 | An EdgeRouter X behind the ISP box: UDP stalls, hardware NAT, IPv6 through a DMZ, ad blocking on 256 MB |
| [02](02-er6p-migration.md) | 2026-11-24 to 12-03 | Quad9 leaves France; the ER-6P replaces a locked ER-X; MTU, renumbering, DNS fallbacks that do not fall back |
| [03](03-local-resolver-study.md) | 2026-12-10 | Resolver and blocker on the router: candidates, Unbound from 2018 packages, a million names, a linear scan, a patch |
| [04](04-upstream-had-fixed-it.md) | 2026-12-11 | Upstream had fixed it first; no patches left; the repository reorganized |
| [05](05-first-router-install.md) | 2026-12-11 | First install on the router: stopped by Unbound 1.6.0's own check; the test that was missing |
| [06](06-phase-b-and-a-current-unbound.md) | 2026-12-12 to 15 | Phase B: the LAN on the stack, fallbacks, a three-day soak; SERVFAIL lost under `strict-order`, reported; a current Unbound, built static and tested under qemu |
| [lessons](lessons.md) | | What went wrong, and the habits that would have prevented it |
