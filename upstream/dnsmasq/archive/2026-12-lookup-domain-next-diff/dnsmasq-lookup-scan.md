# The `lookup_domain()` scan: evidence and reproduction

The technical attachment to the upstream post. Findings with the router numbers are in
[findings.md](../../../../docs/findings/findings.md); this file is how to see the problem yourself in ten minutes on any Linux
machine, and exactly what the patch changes.

## What the code does

`src/domain-match.c`, `lookup_domain()` (dnsmasq 2.85 to 2.93). `daemon->serverarray` holds one entry per
`server=/domain/...`, `address=/domain/...` and `local=/domain/` line, sorted by decreasing `domain_len`
and, within one length, by `hostname_order()` on the name. A query is matched by trying its suffixes,
longest first. For each suffix a binary search runs over the array (`order()` compares the suffix with
the entry: first by length, then by `hostname_order()`). If the search ends on the "query sorts after `try`" side (`low == try`), no entry of the
current length can match, so the code must continue with the next shorter length. It does:

```c
ssize_t len, old = daemon->serverarray[try]->domain_len;
while (++try != daemon->serverarraysz)
  {
    if (old != (len = daemon->serverarray[try]->domain_len))
      {
        crop_query = qlen - len;
        break;
      }
  }
```

The walk is linear in the number of entries that share `old`. Domain lengths of real blocklists are
bunched (most names are 10 to 25 characters), so with a million entries the run of one length is tens of
thousands of entries, and a query whose suffixes miss walks such a run for every suffix that misses.

## Seeing it: the instrumentation patch

`dnsmasq/patches/optional-lookup-stats.patch` adds three counters to `lookup_domain()` and, when the array
has more than 1,000 entries, prints one line per call on stderr:

```
LOOKUP www.google.com iters=4 steps=60 scan=34521
```

`iters` is the number of suffix attempts, `steps` the number of binary-search probes, `scan` the number
of entries walked by the loop above. To reproduce:

```sh
tar xzf dnsmasq-2.91.tar.gz && cd dnsmasq-2.91
patch -p1 < <repo>/dnsmasq/patches/optional-lookup-stats.patch
make -j4 COPTS="-DNO_DBUS -DNO_DHCP -DNO_DHCP6 -DNO_TFTP -DNO_SCRIPT -DNO_AUTH -DNO_IPSET -DNO_NFTSET -DNO_CONNTRACK -DNO_IDN -DNO_INOTIFY -DNO_UBUS"
# any list with about a million local=/domain/ lines, for instance the one blocker-update.sh builds
./src/dnsmasq -d --port=5398 --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts \
    --cache-size=0 --conf-file=blocklist.conf 2> lookup.log &
for n in x.co google.com www.google.com api.openstreetmap.org; do drill -p 5398 @127.0.0.1 $n A >/dev/null; done
grep ^LOOKUP lookup.log
```

(`-d` is required: with `-k` alone dnsmasq closes stderr.) The counts depend on the list, but they are
deterministic for a given list: the table in [findings.md](../../../../docs/findings/findings.md) was reproduced exactly on a
second run (e.g. `google.com` 30,641, `api.openstreetmap.org` 119,903).

## The change

Against dnsmasq 2.93: `upstream/0001-Avoid-a-linear-scan-in-lookup_domain.patch` (a `git format-patch`
file; one commit, `src/domain-match.c`, 40 insertions, 6 deletions). Against 2.91, the same logic as
`dnsmasq/patches/0002-lookup-next-diff.patch`. In outline:

```c
static int *next_diff = NULL;      /* next_diff[i]: first index after i with a different domain_len */
static int next_diff_sz = 0;

/* build_server_array(), after the sort: */
for (count = daemon->serverarraysz - 1; count >= 0; count--)
  if (count == daemon->serverarraysz - 1)                next_diff[count] = daemon->serverarraysz;
  else if (serverarray[count+1]->domain_len != serverarray[count]->domain_len)
                                                          next_diff[count] = count + 1;
  else                                                    next_diff[count] = next_diff[count+1];

/* lookup_domain(), in place of the walk: */
if (next_diff && next_diff_sz == daemon->serverarraysz)
  { if ((try = next_diff[try]) != daemon->serverarraysz)
      crop_query = qlen - daemon->serverarray[try]->domain_len; }
else
  /* the original walk */
```

Cost: 4 bytes per entry (4.7 MB for 1.17 million entries) and one backward pass over the array each time
the array is built. When the table cannot be allocated, or its size no longer matches the array, the
original walk is used, so the worst case is today's behaviour.

## Checking equivalence

`dnsmasq/tests/equiv_test.py conf unpatched-binary patched-binary [extra.conf]` starts both binaries on the
same configuration (the `local=` lines of `conf`, plus `extra.conf` if given), sends the same few tens
of thousands of UDP queries to each and compares the **whole reply** except the id. Query families:
listed names, subdomains of listed names, parents of listed names, random two-label names, random deep
names, names of every length from 1 to 119, a handful of popular names; with `extra.conf`, A and AAAA
queries for names around `address=`, wildcard, nested `server=`/`local=` and short-domain entries. It then
prints the CPU time each process used for 3,000 unlisted queries. The exit status is 1 when any reply
differs.

```sh
python3 -I dnsmasq/tests/equiv_test.py blocklist.conf ./dnsmasq-unpatched ./dnsmasq-patched dnsmasq/tests/extra.conf
```

It listens on ports 5391 and 5392 on 127.0.0.1 and runs the binaries as their default unprivileged user.

## What would change the conclusion

- If a future dnsmasq replaces the sorted array and binary search (the hash-table work discussed on the
  list in 2024), the walk disappears by itself and the patch is moot. That is the right outcome; the
  measurements and the tests are what would carry over.
- If `build_server_array()` is not the only place that changes the array's order or its entries'
  `domain_len`, `next_diff` could go stale. The size check in `lookup_domain()` catches the common case
  (the count changes) but not an in-place reorder. In 2.93 the array is written only in
  `build_server_array()`; see the review note in [dnsmasq-discuss-post.md](dnsmasq-discuss-post.md).
