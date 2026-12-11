# 01. An EdgeRouter X behind the ISP box (January to February 2026)

**Starting point.** A household LAN on gigabit switches (servers with jumbo frames on bonded links), an FTTH
line (1 Gbit/s symmetric) and the ISP's box (SFR NB6VAC) as the router. Symptoms: videos that stalled
before starting, speed tests that hung at start, game lobbies failing. All UDP-heavy (QUIC, game
protocols).

**Diagnosis that was never proven.** An earlier ChatGPT conversation blamed IPv6 path-MTU discovery and the
box's UDP state tracking. The assistant elaborated on it with confident details that were wrong (that the box
advertised MTU 9000, that the switches' LLDP set the servers' MTU, that the new router removed a layer of
NAT): the owner corrected each one. The one robust conclusion: put a router of one's own behind the box and
see.

**Why behind the box, not instead of it.** The owner had once replaced the ISP box with an OPNsense router
impersonating it, and it worked well; but only the owner could repair it. With the box in place, the household
can call the ISP's support when the owner travels. The router went behind the box, on its own subnet, the
box's LAN moved to `192.168.0.0/24`.

**The ER-X.** Bought second-hand for 40 €. Lessons from the first evening: the factory default puts the
management address on `eth0` only (the switch ports are DHCP clients), so it "vanished" when plugged into
`eth1`; a device found at `192.168.1.20` in "TFTP recovery" was in fact an old PoE switch; modern OpenSSH and
Firefox refuse old devices' ciphers (`security.tls.version.min = 1` in Firefox reached it). The
configuration went through several failed commits (the ER-X's MTU ceiling of 2018 bytes; switch ports that
cannot be deleted while in `switch0`; static and DHCP addresses refused on the same interface).

**Result.** Videos and speed tests stopped stalling. Throughput was unchanged. What exactly was fixed was
never established, which the owner noted with some frustration. A real finding: with hardware NAT off the ER-X
routed 340 Mbit/s with `ksoftirqd` saturating a core; `set system offload hwnat enable` and a reboot gave
935 Mbit/s with the CPU idle.

**Ad blocking on the ER-X.** A blocklist in the EdgeOS dnsmasq: the `conf-dir` option was apparently not
honoured (dnsmasq ran with `-7 /etc/dnsmasq.d`), a symlink into `/etc/dnsmasq.d` plus a `post-config.d` script
did the job (97 % on an ad-block test page). Later: enabling Traffic Analysis exhausted the ER-X's 256 MB and
the kernel killed dnsmasq; large lists also proved too much, and blocking moved to a Pi-hole on a LAN server.

**IPv6.** The box gives its own LAN a /64 and does not delegate a prefix. The router's DHCPv6 client failed
with "DUID file corrupted" (an EdgeOS file-format issue that was worked around, not understood), which turned
out not to matter: the box has a "DMZ pour l'IPv6" page that routes a second /64 to a next hop. The router got
a SLAAC address in the box's /64 on its WAN side and advertised the DMZ /64 on the LAN.

**Then.** The ER-X ran until November. Its admin password was lost after a firmware upgrade changed the
password rules and the new password was not recorded.
