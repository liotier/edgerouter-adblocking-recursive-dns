# Methodology: how each finding was collected

The aim of this file is that a reader can judge the evidence and repeat it. For each result: where it ran,
with what, which script, and what limits it. Figures are in [findings.md](findings.md).

## Two environments, and why both

| | Router | Sandbox |
|---|---|---|
| What | EdgeRouter 6P, EdgeOS 3.0.1, in production behind the ISP box | Ubuntu 24.04 VM in the cloud, 2 cores, outbound network through an allow-list |
| Used for | Everything that needs the target: CPU per query, memory, the NSS failure, the Unbound pilot, the first real build of the blocklist | Building (native and cross), source reading, instrumentation, equivalence tests, qemu-user runs of MIPS binaries, script tests |
| Operated by | The owner, pasting commands and pasting the output back; no remote access from the sandbox | The assistant |
| Weakness | One router, one list, one run per row; timing resolution 10 ms per 1,000 queries | Shared VM: timings vary between runs; qemu proves behaviour, not speed |

Consequences: **performance claims rest on the router runs only**; sandbox timings are given for scale,
not as results. **Correctness claims rest on the sandbox**, where complete replies can be compared.

## Safety rules during the work

- The router is in production: no change to the EdgeOS configuration was made by any script here.
  Every test used throwaway dnsmasq instances on port 5399 with `ulimit -v 700000` (a runaway process
  dies instead of exhausting the 840 MB), `nice -n 19`, and its own `--pid-file`.
- Nothing was run from `apt-get upgrade`; Unbound was unpacked from `.deb` files with `dpkg-deb -x` and run
  from its own directory with `LD_LIBRARY_PATH`, so no system file changed.
- Private data stays out of the repository: the 1.2 million name list (an export of one household's
  Pi-hole adlists), Pi-hole query logs, addresses and host names. The replay of real query logs against the
  list is designed to run on the owner's machines and return only a filtered summary.

## Step by step

### 1. Survey of the router
`uname -m`, `/etc/os-release`, `free -m`, `nproc`, `dnsmasq --version`, `/etc/nsswitch.conf`,
`systemctl --version`. Established: 32-bit big-endian MIPS32r2 userland on a
64-bit kernel, glibc 2.24, no swap, `passwd: compat` / `group: compat`, no `dig`, no `timeout`.
The ELF flags of the router's own dnsmasq (`0x70001007`, o32, mips32r2) were the target for the cross
build, and `dnsmasq/build-static.sh` prints the flags of every build.

### 2. Does a million-entry list fit at all? (`bench/dm-scale-test.sh`)
For list sizes 100,000, 400,000 and N: write `local=/name/` lines, start dnsmasq under `ulimit -v`, wait
until it answers, read `VmPeak/VmRSS/VmHWM` from `/proc/PID/status`, and query three listed names and two
unlisted ones. Result: memory is about 50 bytes per entry; load takes seconds; no thrashing.
An early inference from the sandbox that stock dnsmasq was "probably unfit" was refuted for memory and
load by this step, and confirmed for per-query CPU by the next.

### 3. CPU per query (`bench/dm-cpu-test.sh`, `bench/dm-knee-test.sh`)
After the daemon answers: 1,000 queries for names that are not on the list (`u1.zz-probe.example.net` to
`u1000...`), issued one at a time with `drill` over loopback; the daemon's CPU is the difference of
`utime + stime` (fields 14 and 15 of `/proc/PID/stat`) before and after, divided by 1,000 and converted
with `CLK_TCK` (100). `dm-cpu-test.sh` also measures listed names and an idle baseline; `dm-knee-test.sh`
steps through seven list sizes, splits user and system time and counts page faults.

Limits: tick resolution 10 ms over 1,000 queries gives 10 µs granularity; `drill` is not `dig` because
the router has no `dig` (and so its own CPU is not counted); one run per size; the daemon runs with
`--cache-size=150` so repeated names would hit the cache: the probe names are all distinct for that reason.
The stock-versus-patched comparison used the same scripts, the same list in the same order, and the same
router, one after the other.

### 4. Locating the cause
The number that stands out in step 3 is user time, not system time and not page faults: computation inside
the daemon. Candidates considered: the binary search (logarithmic by design, 20 comparisons), the
`qsort` at load (one-off), memory effects (excluded by zero faults). Reading `lookup_domain()` in the 2.91
source found the walk described in [dnsmasq-lookup-scan.md](dnsmasq-lookup-scan.md). It was then
**counted, not assumed**: three counters and one `fprintf` in the function
(`dnsmasq/patches/optional-lookup-stats.patch`), run with `-d` on the 1.17 million entry list, queries
issued with `drill`. The per-entry cost (3 ns native, about 150 ns implied on the router) follows from the
counts and the timings and is an inference. The loop was compared by eye with the 2.92 and 2.93 tarballs.

### 5. The patch and its checks
`next_diff` is a pure precomputation of what the loop computes, so the first check is by reading. The
mechanical checks are `dnsmasq/tests/equiv_test.py` (see [dnsmasq-lookup-scan.md](dnsmasq-lookup-scan.md))
on x86-64 native builds of the unpatched and patched sources (2.91; and 2.93 for the upstream version),
and the same script against the cross-built MIPS binaries under `qemu-mips` on a subset (the full
list under qemu is slow). The router then ran step 3 again with the patched static binary.

Not covered, and said so in the upstream draft: `--address=/#/`, DNSSEC-validating configurations,
long-running behaviour under reloads (`SIGHUP` does not re-read `conf-file` lines of `local=`, so the
blocker is restarted to load a new list).

### 6. The static build and the NSS failure
The first static binary aborted at start on the router. The sandbox test had passed because the sandbox's
`/etc/nsswitch.conf` says `files`; the router's says `compat`. The diagnosis rests on the abort message
and on the router's `nsswitch.conf`; the rebuilt binary was then also run under `qemu-mips` with `compat`
set in the sandbox's `/etc/nsswitch.conf` (set temporarily, restored and checked afterwards).
The rebuilt binary was checked on the router (uid and gid 65534, NXDOMAIN for a listed name, REFUSED for
an unlisted one with no upstream). Lesson: test a static binary under the target's NSS configuration.

### 7. Unbound on the router
The `.deb` files of Debian stretch's Unbound 1.6.0-3+deb9u2 and its libraries come from
`archive.debian.org`; their SHA-256 values are pinned in `unbound/SHA256SUMS`, taken from the `Packages`
index whose `Release.gpg` was verified against the Debian stretch release key (the pinned values were
re-derived and re-checked on 2026-12-11). Checks run: `unbound-checkconf`; a query for a signed name with
`drill -D` shows the `ad` flag; a deliberately broken zone gives SERVFAIL; resident memory about 12 MB.
`LD_LIBRARY_PATH` points at the extracted libraries. The pilot found the `control-enable` trap (Debian's
1.6.0 listens on 127.0.0.1:8953 for `unbound-control` and fails without keys).

### 8. The updater
`blocker/blocker-update.sh` was written for failure first. Tests (`tests/test-updater.sh`, synthetic lists
served over localhost): first build; unchanged rerun; truncated download; an HTML error page; every
source unreachable (stale caches keep the list); a list that shrinks by more than 30 % is refused and
keeps the caches; bad configuration (exit 2); a changed source; restart failure with rollback (exit 3);
removal of a source; the no-change early exit. The fail-safe behaviours were also exercised outside the test
harness (unchanged rerun, a dead source with a cached copy, a truncated download, a refused shrink, a list
rejected by `dnsmasq --test`, an apply with rollback). The real build on the router took about
3 minutes 20 seconds wall-clock for 1,172,282 entries.

### 9. The workload
Query counts come from the FTL database of the household's Pi-hole (aggregates only: queries per day for
seven days, busiest seconds). No query names are used or stored here.

### 10. Upstream context
Mailing-list archives were searched for the code's history and for Leonid Evdokimov's threads; the links
are in [dnsmasq-discuss-post.md](dnsmasq-discuss-post.md). What was read: the announcement of 2.86, the
2021 thread on partial denial of service with large lists, three 2024 messages of Leonid Evdokimov. What was
not read: his patches (none are linked), nor the project's git history.

## Reproducing the headline result

1. A router or any Linux box with dnsmasq 2.91 or later and `drill` (package `ldnsutils`).
2. A list of about a million names: `blocker/blocker-update.sh build` with the shipped `sources.conf.example`
   makes `var/blocklist.conf`; one name per line for the bench scripts is
   `sed -n 's|^local=/\(.*\)/$|\1|p' blocklist.conf > domains.txt`.
3. `bench/dm-knee-test.sh domains.txt /path/to/dnsmasq` (stock), then again with the patched binary
   (`dnsmasq/build-static.sh` for the router, a native build with the patches elsewhere).
4. Compare the `cpu_us/q` column. Report the CPU model, `CLK_TCK`, the dnsmasq versions and the list size.
5. `dnsmasq/patches/optional-lookup-stats.patch` plus a few `drill` queries gives the scan counts.

## Known weaknesses of the evidence

- One router, one list, single runs. The 2.85 and the static 2.91 binaries gave identical numbers before
  the patch (both share the loop); the patched run was done once.
- The knee position is not explained.
- The sandbox equivalence test is large but synthetic; real traffic was not replayed through both builds.
- Sizes are tied to one list's length distribution. A list with a flatter length distribution would
  show a smaller cost, a more clustered one a larger.
