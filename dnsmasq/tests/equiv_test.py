#!/usr/bin/env python3
"""Compare the answers of two dnsmasq builds (unpatched vs next-diff patched) on the same local= list,
and measure the CPU time each spends on unlisted queries.
Usage: equiv_test.py conf unpatched_bin patched_bin [extra.conf]
  conf        a dnsmasq file with local=/domain/ lines (e.g. the blocklist.conf built by blocker-update.sh)
  extra.conf  optional: more configuration lines (address=, wildcard, nested server= ...) and the names
              around them are queried with A and AAAA as well (see extra.conf in this directory)
Rcodes, and the answer sections of the extra names, must be identical for every query."""
import os, random, re, socket, struct, subprocess, sys, tempfile, time

conf_in, binA, binB = sys.argv[1:4]
extra_in = sys.argv[4] if len(sys.argv) > 4 else None
random.seed(11)
TMP = tempfile.mkdtemp(prefix="equiv.")
CONF = os.path.join(TMP, "equiv.conf")

# test conf: local= lines only (nothing is forwarded), plus the optional extra lines
names = []
with open(CONF, "w") as out:
    for line in open(conf_in):
        if line.startswith("local=/"):
            out.write(line)
            names.append(line[7:].rstrip("\n").rstrip("/").rstrip("."))
    extra_names = []
    if extra_in:
        for line in open(extra_in):
            if line.strip() and not line.startswith("#"):
                out.write(line)
                m = re.match(r"(?:address|local|server)=/([^/]+)/", line)
                if m:
                    d = m.group(1).lstrip("*")
                    extra_names += [d, "www." + d, "a.b." + d, "x" + d, "y.x" + d, "com." + d]
print("listed entries:", len(names), " extra names:", len(extra_names))

def label(n):
    return "".join(random.choice("abcdefghijklmnopqrstuvwxyz0123456789-") for _ in range(n)).strip("-") or "x"

tlds = sorted({n.rsplit(".", 1)[-1] for n in names})
popular = ["google.com", "www.google.com", "github.com", "wikipedia.org", "fr.wikipedia.org", "cdn.jsdelivr.net",
           "api.openstreetmap.org", "lemonde.fr", "x.co", "a.b.c.d.e.f.example.com", "example.org",
           "localhost", "nodots", "com", "org", "fr", "a.fr", "ab.fr"]
q = []
q += random.sample(names, 6000)                                              # listed
q += [random.choice(["www.", "a.b.", "x1."]) + n for n in random.sample(names, 6000)]   # subdomains of listed
q += [n.split(".", 1)[1] for n in random.sample(names, 6000) if n.count(".") >= 2]     # parents
q += [label(random.randint(1, 20)) + "." + random.choice(tlds) for _ in range(6000)]   # random 2-label
q += [".".join(label(random.randint(1, 12)) for _ in range(random.randint(2, 6))) + "." + random.choice(tlds)
      for _ in range(6000)]                                                  # random deep names
q += popular
for L in range(1, 120):                                                      # every length
    s = (label(max(1, L - 4)) + ".com")[:L].strip(".")
    if s:
        q.append(s)
q = [x for x in q if x and len(x) < 250 and all(0 < len(p) < 64 for p in x.split("."))]
print("queries:", len(q))

def build(name, qtype=1, qid=1):
    b = struct.pack(">HHHHHH", qid, 0x0100, 1, 0, 0, 0)
    for p in name.split("."):
        b += bytes([len(p)]) + p.encode()
    return b + b"\x00" + struct.pack(">HH", qtype, 1)

def start(binpath, port):
    p = subprocess.Popen([binpath, "-k", f"--port={port}", "--listen-address=127.0.0.1", "--bind-interfaces",
                          "--no-resolv", "--no-hosts", "--cache-size=0", "--conf-file=" + CONF,
                          "--pid-file=%s/equiv-%d.pid" % (TMP, port), "--log-facility=/dev/null"])
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(0.5)
    for _ in range(120):
        try:
            s.sendto(build("example.org"), ("127.0.0.1", port)); s.recvfrom(512); break
        except OSError:
            time.sleep(0.5)
    return p, s

def cpu(pid):
    f = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()
    return (int(f[11]) + int(f[12])) / os.sysconf("SC_CLK_TCK")

def rcodes(sock, port, names_, qtype=1, full=False):
    """rcode of every answer (or the whole reply minus the id when full=True)"""
    out = []
    for i, n in enumerate(names_):
        sock.sendto(build(n, qtype, i & 0xffff), ("127.0.0.1", port))
        try:
            d, _ = sock.recvfrom(1500)
            out.append(d[2:] if full else d[3] & 0x0f)
        except OSError:
            out.append(-1)
    return out

pA, sA = start(binA, 5391)
pB, sB = start(binB, 5392)
rA = rcodes(sA, 5391, q); rB = rcodes(sB, 5392, q)
diff = [(n, a, b) for n, a, b in zip(q, rA, rB) if a != b]
from collections import Counter
print("rcodes unpatched:", dict(Counter(rA)), " patched:", dict(Counter(rB)))
print("DIFFERENCES:", len(diff), diff[:5])
if extra_names:
    xdiff = []
    for qt in (1, 28):
        a = rcodes(sA, 5391, extra_names, qt, full=True); b = rcodes(sB, 5392, extra_names, qt, full=True)
        xdiff += [(n, qt) for n, x, y in zip(extra_names, a, b) if x != y]
    print("extra names: %d queries (A and AAAA), whole replies compared, DIFFERENCES: %d %s" % (2 * len(extra_names), len(xdiff), xdiff[:5]))
    diff += xdiff

unl = [label(random.randint(1, 20)) + "." + label(random.randint(3, 12)) + "." + random.choice(["net", "com", "org", "fr"]) for _ in range(3000)]
res = {}
for tag, p, s, port in (("unpatched", pA, sA, 5391), ("patched", pB, sB, 5392)):
    c0 = cpu(p.pid); rcodes(s, port, unl); c1 = cpu(p.pid)
    res[tag] = (c1 - c0) / len(unl) * 1e6
print("CPU per unlisted query: unpatched %.0f us, patched %.0f us" % (res["unpatched"], res["patched"]))
for p in (pA, pB):
    p.terminate()
sys.exit(1 if diff else 0)
