# 0001. Resolve on the router, recursively

**Context.** Until December 2026 the LAN's DNS went router → Pi-hole (on a LAN server) → public resolvers.
Two failures in a month: Quad9 left France (2026-11-24) and the fallbacks that replaced it stopped answering
from this network; and the Pi-hole host is one more box whose maintenance or failure takes the whole LAN's
name resolution down. The router must be up anyway.

**Decision.** Run a recursive, validating resolver and the blocklist on the router itself. Public resolvers
become an optional, off-by-default fallback.

**Consequences.** No dependency on any other host or resolver for resolution; blocklist servers are needed
only to refresh lists, and a failed refresh keeps the last good list. Costs: the router's CPU and memory
(measured affordable: about 75 MB), first lookups slower than through a warm public cache (20 to 200 ms),
DNSSEC validation that depends on the router's clock, and software maintenance on a frozen firmware.

**Reopen if.** The router cannot keep up (CPU per query, memory), or the clock-at-boot problem cannot be
solved without a public fallback.
