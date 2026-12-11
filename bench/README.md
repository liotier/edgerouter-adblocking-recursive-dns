# bench: measuring dnsmasq with a large `local=` list

Three scripts that start a **throwaway** dnsmasq on 127.0.0.1:5399 (not the production one), load the first
N names of a list as `local=/name/`, and query it. They are what produced the router table in
[docs/findings/findings.md](../docs/findings/findings.md); how to read them is in [docs/findings/methodology.md](../docs/findings/methodology.md).

| Script | Question | Output |
|---|---|---|
| `dm-scale-test.sh` | does it load, how much memory, does a listed name answer NXDOMAIN? | load time, `VmPeak/VmRSS`, answers for three listed and two unlisted names, at 100,000, 400,000 and N entries |
| `dm-cpu-test.sh` | what does one query cost? | CPU per query for listed, unlisted and idle series |
| `dm-knee-test.sh` | where does the per-query cost rise, and is it user or kernel time? | one row per list size (1,000 to N): load seconds, peak RSS, CPU, user and system microseconds per query, page faults |

## Use

```sh
# a list of names, one per line, lower case, no duplicates (make one from your own blocklist.conf):
sed -n 's|^local=/\(.*\)/$|\1|p' /config/user-data/localdns/var/blocklist.conf | head -n 1204481 > domains.txt

./dm-knee-test.sh domains.txt /usr/sbin/dnsmasq                                   # stock
./dm-knee-test.sh domains.txt /config/user-data/localdns/bin/dnsmasq-blocker      # upstream master (9e457b1 and later)
```

The scripts pass `--user= --group=` so that a static build (which cannot resolve user names on EdgeOS)
runs; the throwaway instance then keeps the privileges it was started with (root, on loopback only).

Requirements: `bash`, `awk`, `drill` (package `ldnsutils`; on the router the installer provides
`/config/user-data/localdns/bin/drill`, and `DRILL=` points the scripts at it), `getconf`, and a dnsmasq
binary that accepts `--port`. The router has no `dig` and no `timeout`; the scripts need neither.

## Safety

Each run is `nice -n 19` and under `ulimit -v 700000` (a runaway dnsmasq dies at 700 MB of address space
instead of exhausting the router), listens on loopback only, and writes its configuration next to the
list file (`blk-knee.conf`, `blk-test.conf`) and a pid file under `/tmp`. Run them in a quiet hour and
not on a router that is short of memory. They do not touch the EdgeOS configuration.

## Interpreting

- Probe names are distinct (`u1.zz-probe.example.net`, `u2...`), so the dnsmasq cache (set to 150 entries)
  cannot answer them; the cost measured is that of resolving a name that is **not** on the list, the common
  and worst case.
- CPU is read from `/proc/PID/stat` (fields 14 and 15, ticks of `CLK_TCK` = 100): 1,000 queries per row
  give a granularity of 10 microseconds. Differences under about 30 microseconds are noise.
- `drill`'s own CPU is not counted (it is another process); the queries are sent one at a time, so the
  query rate is bounded by `drill`'s start-up cost, not by dnsmasq.
- The "VmHWM 4 kB" at 1,000 entries in one row of the 2.91r3 table is an artefact of the script reading
  the process before it finished loading; ignore it.
- One run per cell: repeat before quoting a difference smaller than about 20 %.
