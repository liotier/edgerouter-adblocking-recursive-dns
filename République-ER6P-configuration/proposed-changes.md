# Proposed changes to kampala (not applied)

Reviewed on 2026-12-11 against [config/config.boot](config/config.boot) (saved 2026-12-03). Each block is
independent. Method for each: `configure`, paste, `compare`, `commit` (not `save`), test, then `save`; to undo
before `save`, `exit discard` (if not committed) or `load` then `commit` (if committed). None of this was
tested on the router.

## 1. Inbound IPv4 filter on both WAN ports (`WAN_IN`)

**Why.** Forwarded IPv4 from the WAN to the LAN is not filtered at all today. NAT hides the LAN from the
Internet (and the ISP's CGNAT hides the router), but any host on the WAN segment can route to
`192.168.1.0/24` through the router: on `eth1` that is the box's LAN (its Wi-Fi, if enabled, or anything
plugged into it). The EdgeOS wizard creates this rule set; ours was written by hand and missed it.

```
set firewall name WAN_IN default-action drop
set firewall name WAN_IN description "WAN to LAN (IPv4)"
set firewall name WAN_IN rule 10 action accept
set firewall name WAN_IN rule 10 description "Allow established/related"
set firewall name WAN_IN rule 10 state established enable
set firewall name WAN_IN rule 10 state related enable
set firewall name WAN_IN rule 20 action drop
set firewall name WAN_IN rule 20 description "Drop invalid state"
set firewall name WAN_IN rule 20 state invalid enable
set interfaces ethernet eth1 firewall in name WAN_IN
set interfaces ethernet eth2 firewall in name WAN_IN
```

Test: browse, a speed test, a video call, a game lobby (UDP); `show firewall name WAN_IN statistics`.

## 2. `eth2` (direct-to-ONT) must not open the LAN to IPv6

**Why.** `eth2` is the planned fallback when the box fails. As configured, if the ONT is ever plugged into
it, prefix delegation puts global addresses on the LAN and **no forward filter applies**: `WANv6_IN` is
attached to `eth1` only. Also, DHCPv6 replies (UDP 547 to 546) are not "established" for conntrack
(the request went to a multicast address), so `WANv6_LOCAL` drops them and prefix delegation would fail.

```
set interfaces ethernet eth2 firewall in ipv6-name WANv6_IN
set firewall ipv6-name WANv6_LOCAL rule 40 action accept
set firewall ipv6-name WANv6_LOCAL rule 40 description "DHCPv6 replies (prefix delegation on eth2)"
set firewall ipv6-name WANv6_LOCAL rule 40 protocol udp
set firewall ipv6-name WANv6_LOCAL rule 40 source port 547
set firewall ipv6-name WANv6_LOCAL rule 40 destination port 546
```

No effect while `eth2` has no cable; harmless on `eth1`, which uses SLAAC only.

## 3. Never be locked out again: SSH key login

**Why.** The ER-X was lost to a forgotten password. A key in the configuration (public, so it may live in
this repository) gives a second way in. Copy your public key to the router first (`scp ~/.ssh/id_ed25519.pub
admin@192.168.1.1:/tmp/`), then:

```
loadkey admin /tmp/id_ed25519.pub
```

`commit`, then open a **new** session with the key before closing the old one. Only after that, optionally,
`set service ssh disable-password-authentication` (and keep the password in the password manager: the GUI
and the serial console still use it). Then refresh this directory with `tools/pull-config.sh`: the key will
appear under `public-keys`, which the sanitizer keeps.

## 4. Web interface without legacy ciphers

```
set service gui older-ciphers disable
```

Test: the GUI still opens in your browser. Revert if an old browser of yours needs it.

## 5. Clock at boot (check first, change only if needed)

**Why.** The router starts in 2015 and gets the time from NTP servers named, not addressed
(`0.fr.pool.ntp.org`). Today the router's own lookups probably go to the box's DNS (the `eth1` DHCP option
`name-server update`), which does not validate DNSSEC, so NTP works at boot. Once the local resolver is
in place, LAN clients depend on a validating Unbound, which fails everything signed until the clock is right.

Check, after a reboot: `date` (first minute), `show ntp`, `cat /etc/resolv.conf`. If `resolv.conf` lists the
box (`192.168.0.1`) the bootstrap path is independent of the stack and nothing needs to change. If it
lists `127.0.0.1`, add one NTP server by address, for instance PTB's (`ptbtime1.ptb.de`, a German metrology
institute; look its address up and check its stability before pinning it).
