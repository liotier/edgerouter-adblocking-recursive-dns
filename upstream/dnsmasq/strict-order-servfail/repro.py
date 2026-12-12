#!/usr/bin/env python3
"""--strict-order drops the SERVFAIL (or REFUSED) of the last upstream server: the client gets no reply.

Usage: repro.py /path/to/dnsmasq
Starts a fake upstream on 127.0.0.1:15353 that answers every query with SERVFAIL, then runs dnsmasq on
127.0.0.1:15053 with that single server, without and with --strict-order, and sends one query to each
(3 s timeout). Needs only Python 3 and an unprivileged dnsmasq binary; nothing is installed.
"""
import socket, struct, subprocess, sys, threading, time

UP, DM = 15353, 15053

def fake_upstream():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", UP))
    while True:
        q, a = s.recvfrom(4096)
        i = 12
        while q[i]:
            i += q[i] + 1
        flags = 0x8000 | (struct.unpack(">H", q[2:4])[0] & 0x0100) | 0x0080 | 2   # QR, RD copied, RA, SERVFAIL
        s.sendto(q[:2] + struct.pack(">HHHHH", flags, 1, 0, 0, 0) + q[12:i + 5], a)

def query(name):
    q = struct.pack(">HHHHHH", 0x1234, 0x0100, 1, 0, 0, 0)
    q += b"".join(bytes([len(l)]) + l.encode() for l in name.split(".")) + b"\0" + struct.pack(">HH", 1, 1)
    c = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    c.settimeout(3)
    t = time.monotonic()
    c.sendto(q, ("127.0.0.1", DM))
    try:
        r = c.recv(4096)
        return f"rcode {struct.unpack('>H', r[2:4])[0] & 15} after {1000 * (time.monotonic() - t):.0f} ms"
    except socket.timeout:
        return "no reply within 3 s"

threading.Thread(target=fake_upstream, daemon=True).start()
for extra in ([], ["--strict-order"]):
    p = subprocess.Popen([sys.argv[1], "-k", "--conf-file=/dev/null", "--no-resolv", "--no-hosts",
                          "--cache-size=0", "--user=", "--group=", "--pid-file=", "--listen-address=127.0.0.1",
                          "--bind-interfaces", f"--port={DM}", f"--server=127.0.0.1#{UP}"] + extra,
                         stderr=subprocess.DEVNULL)
    time.sleep(1)
    print(f"{' '.join(extra) or '(default)':16} {query('example.test')}")
    p.terminate(); p.wait()
