# 0003. Block with a separate dnsmasq instance

**Context.** A million-name list must be loaded somewhere. Candidates: the front dnsmasq, Unbound
(`local-zone`), AdGuard Home (published for MIPS), Pi-hole FTL (no MIPS build), Technitium (.NET: no MIPS).

**Decision.** A second dnsmasq on loopback, answering NXDOMAIN for listed names (`local=/name/`, subtree
semantics) and forwarding the rest to Unbound.

**Why.** Same program the router already trusts; subtree blocking and per-name exemptions
(`server=/name/...`) for free; measured cost about 50 bytes per name; a list refresh restarts only this
instance, and a malformed list cannot stop the front. The front's 2.85 had the per-query scan problem;
Unbound's `local-zone` costs about five times the memory per name (same list, sandbox, x86-64: 699 MB against
133 MB); AdGuard Home was not evaluated.

**Consequences.** One more process and binary. No CNAME inspection (Pi-hole had it). A restart takes about
10 s per refresh, during which queries fall through to Unbound unfiltered.

**Reopen if.** dnsmasq's proposed `--blocklist` lands (8 bytes per name, CNAME-target blocking), or CNAME
cloaking turns out to matter in this household's traffic.
