# Concepts: a resolver that blocks, on the router

Read this first if you want to build the same thing, on an EdgeRouter or on any Linux router. It explains
the ideas behind the design and the traps met along the way; the EdgeRouter 6P procedure is in
[deployment.md](deployment.md), other hardware in [other-routers.md](other-routers.md).

## 1. Forwarding and recursion

A **forwarder** passes each question to another resolver (your ISP's, or a public one such as Quad9) and
caches the answer. A **recursive resolver** asks the root servers, then the top-level domain's servers,
then the domain's own servers, and caches what it learns.

| | Forwarding | Recursion |
|---|---|---|
| Who sees your queries | the upstream resolver, in full | each authoritative server sees the part it serves (less with QNAME minimisation) |
| Who can censor or withdraw | the upstream resolver (court orders, policy, a decision to leave a country) | only the domain's own operator, or someone filtering your traffic |
| First lookup of a name | fast (the upstream's cache is warm) | slower: 20 to 200 ms on the ER-6P, measured |
| Dependencies | the upstream must be up and reachable | only the DNS itself |

Public resolvers are not a stable foundation: in November 2026 Quad9 stopped serving France rather than
apply a court-ordered block, OpenDNS had left France for the same reason in 2024, and two other resolvers
tried here stopped answering from this network. Those that stay carry the orders: on 2026-04-17 the Paris
Judicial Court ordered Google, Cloudflare, Quad9 and DNS4EU, among others, to block 37 sports-streaming
domains at Canal+'s request, and Whalebone, which runs DNS4EU, complied and applies the blocks worldwide, not
only to French users ([TorrentFreak, 2026-04-29](https://torrentfreak.com/eu-funded-dns-provider-must-block-pirate-sites-french-court-rules/)).
A resolver on the router depends on none of them.
Recursion is not invisible: the ISP still sees the traffic, and can filter it. It removes the middleman, not
the network.

## 2. Blocking at the DNS level

A DNS blocker answers "this name does not exist" (NXDOMAIN) or "this name is at 0.0.0.0" for names on a
list. It protects every device on the network, including those where no ad blocker can be installed. It
has limits, and they shape expectations:

- **Granularity is the name.** It cannot block a path (`example.com/ads/`), an element of a page, or ads
  served from the same name as the content (most video platforms). A browser ad blocker remains useful.
- **Subtree or exact.** Pi-hole matches a listed name exactly unless the list uses the Adblock syntax
  (`||name^`); dnsmasq's `local=/name/` blocks the name **and everything below it**. A list written for exact
  matching becomes wider in dnsmasq. Wider blocks more, which is the safe direction, but a listed
  `cdn.example.com` also blocks `static.cdn.example.com`.
- **CNAME cloaking.** A tracker can hide behind a name of the site itself (`metrics.shop.example CNAME
  tracker.example`). A blocker that only looks at the question misses it; Pi-hole's FTL also inspects the
  names in the answer. dnsmasq does not (yet).
- **Bypass.** A device with its own DNS setting (DNS over HTTPS in a browser, "private DNS" on a phone)
  never asks the router. Stopping that is a firewall policy, not a resolver feature.

## 3. DNSSEC, and why the clock matters

A validating resolver checks signatures from the root down. Signatures carry validity dates, so **a
validator with a wrong clock rejects everything signed**, and even fails to prove that an unsigned zone is
unsigned, which in practice means it resolves nothing. Routers without a battery-backed clock start in the
past (the ER-6P starts in 2015) and need NTP, and NTP needs name resolution: a deadlock unless the router's
own lookups use another path, or NTP is configured by address, or a non-validating fallback exists.
Check your router's clock right after a reboot before trusting a validator on it.

The root key also changes, rarely (2018, then KSK-2024 in use since October 2026). A resolver with a fixed
trust anchor must be updated by hand when that happens; one with RFC 5011 tracking does it itself.

## 4. Designing for failure

The rule here: **blocking may degrade, resolution may not.**

- Keep the router's own resolver (the one DHCP points clients at) in front, and plug the blocker and the
  recursive resolver behind it as upstreams. Removing the stack is then a two-line change.
- Order the upstreams: blocker first, resolver second. If the blocker is down, queries go to the resolver
  unfiltered, not nowhere.
- Never let a list update break the service: keep the last good copy of every source, refuse a list that
  changes size implausibly, test the new configuration before loading it, roll back if the restarted
  blocker does not answer.
- Bound memory: a process with a million entries can grow; on a router without memory cgroups an
  address-space limit (`LimitAS`) makes it die instead of taking the router down.

**How "first, then second" really works in dnsmasq.** With `strict-order`, the EdgeOS dnsmasq (it reports 2.85; 2.90 code) tries servers in
order but does not retry by itself: it moves to the next server when the **client** retries (a client that
tries once fails), and at once on a SERVFAIL only when the client sent no EDNS option. After the last server
fails, the client gets no reply at all. Newer versions retry more eagerly. Know your version's behaviour
before you count on a fallback ([findings.md, section 6](../findings/findings.md#6-side-findings)).

## 5. Scale: a million names

Community blocklists add up to a million names and more. What that costs depends on the program:

| Program, 1.2 million names | Memory | Cost per query |
|---|---|---|
| dnsmasq before commit 9e457b1 (any release up to 2.93) | about 50 bytes per name (32-bit MIPS) | grows with the list: 6.7 ms on a 1 GHz MIPS core |
| dnsmasq with 9e457b1 (master since 2026-11-29, 2.94 and later) | about 50 bytes per name | flat: about 0.2 ms on the same core (measured with our equivalent patch; the upstream build's router run is pending) |
| Unbound with one `local-zone` per name | about 440 bytes per name (699 MB for 1.6 million, sandbox, x86-64, Unbound 1.19) | not measured here |
| proposed dnsmasq `--blocklist` (not merged) | about 8 bytes per name | 0.5 to 1.2 µs of lookup on a Cortex-A53 (author's figures, 231,175 names) |

The second row is why this project could stay simple: what took a patch on 2026-12-10 is now upstream.

## 6. Privileges

The blocker and the resolver parse data that strangers control (lists from the web, answers from any DNS
server on the Internet). Neither needs root: both listen on loopback ports above 1024. Run them as an
unprivileged user from the init system. A static binary on a system whose user database needs dynamically
loaded modules (glibc NSS) cannot look a user up; let the init system drop privileges and tell the program
not to ([building.md](building.md#static-glibc-and-nss)).
