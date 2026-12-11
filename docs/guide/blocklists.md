# Blocklists

What the shipped `localdns/blocker/sources.conf.example` contains, why, and what is still a judgement call. The
list of URLs is configuration, not code: edit `etc/sources.conf` on the router
([operations.md](operations.md)). Figures were measured on 2026-12-10 from the files as served that day;
list sizes change daily.

## Formats and what they mean for a subtree blocker

The blocker uses `local=/name/`, which blocks **the name and every name below it**. The source formats
do not all mean that:

| Format | Example line | Meaning in the source list | Meaning here |
|---|---|---|---|
| `hosts` | `0.0.0.0 ads.example.com` | exactly that name | the name and its subdomains |
| `plain` | `ads.example.com` | exactly that name | the name and its subdomains |
| `abp` | `\|\|ads.example.com^` | the name and its subdomains (Adblock Plus syntax) | the same |

So hosts and plain entries become **wider** here than in a resolver that matches exact names. Wider is the
direction that blocks more, not less; the risk is a listed parent whose subdomains you need (a CDN host
listed as `cdn.example.com` also blocks `static.cdn.example.com`). `etc/allow.txt` is the remedy: a name there
is forwarded to Unbound as usual and overrides a blocked parent. Spot check on 30 shared parent domains
found none listed as a bare entry; a replay of real query logs is the proper test and was **not done** (see
below).

ABP lines with options (`$third-party`, `$important`, `@@` exceptions, wildcards, paths) are **rejected**
by the parser, not approximated: they express things a DNS answer cannot. The log line `parsed=N rejected=M`
per source shows the proportion.

The builder drops every name that is covered by a listed parent (`a.b.example` when `b.example` is listed): a
no-op for matching, 56,204 fewer entries on the 2026-12-10 build.

Blocking answers **NXDOMAIN**, not `0.0.0.0`. Clients treat both as a failure to connect; an NXDOMAIN is
sometimes retried by applications more eagerly than an address that refuses connections. Not measured.

## The shipped set

| Source | Format | Parsed entries (2026-12-10) | Notes |
|---|---|---:|---|
| StevenBlack unified hosts | hosts | 87,679 | https://github.com/StevenBlack/hosts |
| OISD big | abp | 213,020 | https://oisd.nl |
| AdguardDNS (firebog's conversion) | plain | 190,478 | **optional**: 54.5 % of its names are in none of the other lists; the firebog header warns that the conversion from an adblock list contains parsing mistakes, and plain entries become subtree blocks here. Keep or drop. |
| HaGeZi Multi | abp | 173,122 | https://github.com/hagezi/dns-blocklists, adblock form, two mirrors |
| HaGeZi Threat Intelligence Feeds (TIF), full | abp | 826,648 | the largest single contributor to the size (about 60 % of the list: 726,000 of 1,172,000 entries disappear without it); **optional**: see below |

After removal of names covered by a listed parent: **1,172,282 entries** (the router's build; the sandbox
reproduces it within the noise of the day's list updates).

Variants built from the same files (sandbox, same day):

| Variant | Entries |
|---|---:|
| the shipped set (AdguardDNS and TIF full) | 1,172,282 |
| without AdguardDNS | 1,054,077 |
| TIF medium instead of full | 611,096 |
| without AdguardDNS, TIF medium | 492,888 |
| without TIF | 446,130 |
| without AdguardDNS and TIF | 327,749 |

With a blocker that contains upstream's fix (9e457b1) the **size does not change the per-query cost** (0.2 ms from
1,000 to 1.2 million entries, measured with the equivalent patched 2.91), only memory (about 50 bytes per entry) and refresh time (builder CPU and a restart of about ten
seconds). The reasons to drop a list are therefore about false positives and relevance, not performance.

TIF sizes disagree between sources and were not reconciled: the HaGeZi README's stored copy lists 877,274 for
full, 423,067 for medium and 171,979 for mini; the parser here finds 826,648, 264,770 and 129,310 entries
(it rejects lines it cannot represent).

## Lists that were considered and dropped

| List | Why |
|---|---|
| AdAway | 6,518 of its 6,540 entries are in the StevenBlack list |
| a crowd-sourced "YouTube" list | all entries are `googlevideo.com` node names |
| EasyList (firebog's DNS conversion) | 51,631 entries of which only 32 were not covered by the other lists |

## The HaGeZi hosts-form URL: a failing source in the wild

The jsDelivr URL of HaGeZi's **hosts** form (`.../hosts/multi.txt`) returned HTTP 403 with the body "Package
size exceeded the configured limit of 150 MB" on 2026-12-10 (reproduced twice). A resolver that keeps a
cached copy continues to serve a stale list without any visible error: Pi-hole's `gravity` reported "list
unavailable, local copy used". This is the failure the updater is designed for (stale cache per source, a
logged `STALE`). The **adblock** form works through jsDelivr and through raw.githubusercontent.com and is what
`sources.conf.example` uses, with both as mirrors. If you run a Pi-hole with the hosts-form URL, switch it
to the adblock form (`https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/multi.txt`) and
check `SELECT id,status,datetime(date_updated,'unixepoch') FROM adlist;` in `gravity.db` for status 3.

## Open choices

1. **AdguardDNS: keep or drop.** One line in `sources.conf`.
2. **TIF: full, medium, or none.** Medium: swap the two commented lines at the bottom of `sources.conf`.
   TIF is a threat-intelligence feed (malware, phishing, newly registered domains): more likely to hit a
   legitimate site than an ad list, and the largest contributor to size.
3. **Replay.** Before relying on the list, replay a few weeks of real queries (a Pi-hole's FTL database, or a
   resolver log) against the built list and the old setup and compare what is blocked. The tooling for this
   is not in this repository because it needs household data; a recipe is below. Share only a filtered
   summary (counts, and names you are willing to publish).

## Replay recipe (Pi-hole v5 or v6 database)

Per-list hits over the last 30 days, with how many names only that list blocks (it handles ABP entries
stored as `||name^`, matching the name or any parent; validated on a toy database only, not on every
schema version, so treat a wrong-looking result as a query problem first):

```sql
ATTACH '/etc/pihole/gravity.db' AS g;
WITH RECURSIVE
 q(domain) AS (SELECT DISTINCT domain FROM queries WHERE status=1 AND timestamp > strftime('%s','now','-30 day')),
 p(orig,d) AS (SELECT domain,domain FROM q UNION ALL SELECT orig, substr(d,instr(d,'.')+1) FROM p WHERE instr(d,'.')>0),
 hits(address,orig) AS (
   SELECT a.address,q.domain FROM q JOIN g.gravity gr ON gr.domain=q.domain JOIN g.adlist a ON a.id=gr.adlist_id
   UNION
   SELECT a.address,p.orig FROM p JOIN g.gravity gr ON gr.domain='||'||p.d||'^' JOIN g.adlist a ON a.id=gr.adlist_id)
SELECT address, COUNT(*) AS blocked, SUM(only1) AS only_this_list FROM (
  SELECT h.address, h.orig, (SELECT COUNT(*) FROM hits h2 WHERE h2.orig=h.orig)=1 AS only1 FROM hits h)
GROUP BY address ORDER BY blocked DESC;
```

Run it with `pihole-FTL sqlite3 /etc/pihole/pihole-FTL.db "<the above>"` (inside the container for a Docker
install). The output names the lists, not the domains.
