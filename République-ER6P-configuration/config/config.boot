firewall {
    all-ping enable
    broadcast-ping disable
    ipv6-name WANv6_IN {
        default-action drop
        rule 10 {
            action accept
            state {
                established enable
                related enable
            }
        }
        rule 20 {
            action drop
            state {
                invalid enable
            }
        }
        rule 30 {
            action accept
            protocol icmpv6
        }
    }
    ipv6-name WANv6_LOCAL {
        default-action drop
        description "WAN to router (IPv6)"
        rule 10 {
            action accept
            description "Allow established/related"
            state {
                established enable
                related enable
            }
        }
        rule 20 {
            action drop
            description "Drop invalid state"
            state {
                invalid enable
            }
        }
        rule 30 {
            action accept
            description "Allow ICMPv6"
            protocol ipv6-icmp
        }
    }
    ipv6-receive-redirects disable
    ipv6-src-route disable
    ip-src-route disable
    log-martians enable
    name WAN_LOCAL {
        default-action drop
        description "WAN to router (IPv4)"
        rule 10 {
            action accept
            description "Allow established/related"
            state {
                established enable
                related enable
            }
        }
        rule 20 {
            action drop
            description "Drop invalid state"
            state {
                invalid enable
            }
        }
    }
    options {
        mss-clamp {
            interface-type all
            mss 1452
        }
    }
    receive-redirects disable
    send-redirects enable
    source-validation disable
    syn-cookies enable
}
interfaces {
    ethernet eth0 {
        address 192.168.1.1/24
        address 2a02:8424:724a:eb02::1/64
        description LAN
        duplex auto
        ipv6 {
            dup-addr-detect-transmits 1
            router-advert {
                cur-hop-limit 64
                default-lifetime 1800
                link-mtu 1500
                managed-flag false
                max-interval 600
                other-config-flag false
                prefix 2a02:8424:724a:eb02::/64 {
                    autonomous-flag true
                    on-link-flag true
                    preferred-lifetime 2700
                    valid-lifetime 5400
                }
                reachable-time 0
                retrans-timer 0
                send-advert true
            }
        }
        speed auto
    }
    ethernet eth1 {
        address dhcp
        description WAN-via-NB6VAC
        dhcp-options {
            default-route update
            default-route-distance 1
            name-server update
        }
        duplex auto
        firewall {
            in {
                ipv6-name WANv6_IN
            }
            local {
                ipv6-name WANv6_LOCAL
                name WAN_LOCAL
            }
        }
        ipv6 {
            address {
                autoconf
            }
            dup-addr-detect-transmits 1
        }
        mtu 1500
        speed auto
    }
    ethernet eth2 {
        address dhcp
        description WAN-direct-to-ONT
        dhcp-options {
            client-option "send vendor-class-identifier &quot;neufbox_NB6VAC-MAIN-R4.0.47h3&quot;;"
            client-option "send dhcp-client-identifier 1:e4:5d:51:c6:32:08;"
            default-route update
            default-route-distance 10
            name-server update
        }
        dhcpv6-pd {
            duid 00:03:00:01:e4:5d:51:c6:32:08
            pd 1 {
                interface eth0 {
                    prefix-id :1
                    service slaac
                }
                prefix-length /56
            }
            rapid-commit enable
        }
        duplex auto
        firewall {
            local {
                ipv6-name WANv6_LOCAL
                name WAN_LOCAL
            }
        }
        mac e4:5d:51:c6:32:08
        mtu 1500
        speed auto
    }
    ethernet eth3 {
        duplex auto
        speed auto
    }
    ethernet eth4 {
        duplex auto
        speed auto
    }
    ethernet eth5 {
        duplex auto
        speed auto
    }
    loopback lo {
    }
}
protocols {
    static {
    }
}
service {
    dhcp-server {
        disabled false
        hostfile-update disable
        shared-network-name LAN {
            authoritative enable
            subnet 192.168.1.0/24 {
                default-router 192.168.1.1
                dns-server 192.168.1.1
                lease 86400
                start 192.168.1.50 {
                    stop 192.168.1.199
                }
                unifi-controller 192.168.1.3
            }
        }
        static-arp disable
        use-dnsmasq disable
    }
    dns {
        forwarding {
            cache-size 10000
            listen-on eth0
            name-server 192.168.1.3
            name-server 1.1.1.1
            name-server 86.54.11.100
            options strict-order
        }
    }
    gui {
        http-port 80
        https-port 443
        older-ciphers enable
    }
    lldp {
        interface eth0 {
        }
        management-address 192.168.1.1
    }
    nat {
        rule 5000 {
            description "Masquerade eth1"
            outbound-interface eth1
            type masquerade
        }
        rule 5001 {
            description "Masquerade eth2"
            outbound-interface eth2
            type masquerade
        }
    }
    ssh {
        port 22
        protocol-version v2
    }
    unms {
        disable
    }
}
system {
    analytics-handler {
        send-analytics-report false
    }
    crash-handler {
        send-crash-report false
    }
    domain-name liotier.net
    host-name kampala.liotier.net
    login {
        user admin {
            authentication {
                public-keys kitandara {
                    key AAAAC3NzaC1lZDI1NTE5AAAAINqPAFA2a+PCmNuF2LXcP0vg9UuCTbWOTgFhfftxGd6w
                    type ssh-ed25519
                }
            }
            full-name ""
            level admin
        }
    }
    ntp {
        server 0.fr.pool.ntp.org {
        }
        server 1.fr.pool.ntp.org {
        }
    }
    offload {
        hwnat disable
        ipv4 {
            forwarding enable
        }
        ipv6 {
            forwarding enable
        }
    }
    syslog {
        global {
            facility all {
                level notice
            }
            facility protocols {
                level debug
            }
        }
    }
    time-zone Europe/Paris
    traffic-analysis {
        dpi disable
        export disable
    }
}


/* Warning: Do not remove the following line. */
/* === vyatta-config-version: "config-management@1:conntrack@1:cron@1:dhcp-relay@1:dhcp-server@4:firewall@5:ipsec@5:nat@3:qos@1:quagga@2:suspend@1:system@5:ubnt-l2tp@1:ubnt-pptp@1:ubnt-udapi-server@1:ubnt-unms@2:ubnt-util@1:vrrp@1:vyatta-netflow@1:webgui@1:webproxy@1:zone-policy@1" === */
/* Release version: v3.0.1.5862409.250924.1408 */
