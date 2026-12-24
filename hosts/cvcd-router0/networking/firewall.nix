{ config, lib, ... }:

let
  inherit (import ./topology.nix)
    lan1
    lan2
    lanAddress
    usbAddress
    usbMark
    company
    clients
    ssdpGroup
    uplinks
    ;
  inherit (uplinks) wan1 wan2;
  wifi = wan1.device;
  wifiHosts = "192.168.1.2-192.168.1.253"; # Exclude the modem and our own gateway.
  lans = ''{ "${lan1}", "${lan2}" }'';
  wans = ''{ "${wan1.interface}", "${wan2.interface}" }'';
in
{
  networking = {
    nftables.enable = true;
    nftables.tables.company-forward = {
      family = "ip";
      content = ''
        # The main table returns client traffic via .254. Remember flows arriving
        # on .253 and restore just our bit before the reply's routing decision.
        chain prerouting {
          type filter hook prerouting priority mangle; policy accept;
          # Give link-local SSDP searches exactly one routing hop.
          iifname { "${lan1}", "${wifi}" } ip daddr ${ssdpGroup} udp dport 1900 ip ttl 1 ip ttl set 2
          iifname "${lan2}" ip saddr ${clients} ct direction original ct state new ct mark set ct mark | ${usbMark}
          ct direction reply ct mark & ${usbMark} != 0 meta mark set meta mark | ${usbMark}
        }
        chain management {
          tcp dport { 80, 443 } accept
          icmp type echo-request accept
        }
        chain forward {
          type filter hook forward priority filter; policy drop;
          # PPPoE MTU 1492 minus IPv4/TCP headers; never raise a smaller MSS.
          oifname ${wans} tcp flags & syn == syn tcp option maxseg size > 1452 tcp option maxseg size set 1452
          iifname ${wans} tcp flags & syn == syn tcp option maxseg size > 1452 tcp option maxseg size set 1452
          # SSDP shares its group with WS-Discovery. Route only SSDP.
          iifname "${lan1}" oifname "${wifi}" ip saddr ${clients} ip daddr ${ssdpGroup} udp dport 1900 accept
          iifname "${wifi}" oifname "${lan1}" ip saddr ${wifiHosts} ip daddr ${ssdpGroup} udp dport 1900 accept
          ip daddr 224.0.0.0/4 drop
          # Only directly attached company clients can initiate station connections.
          iifname ${lans} oifname "${wifi}" ip saddr ${clients} ip daddr ${wifiHosts} accept
          oifname "${wifi}" ip daddr ${wifiHosts} ct state established,related accept
          # The physical Ethernet ports never act as Internet gateways.
          iifname ${lans} oifname "${wifi}" ip saddr ${clients} ip daddr ${wan1.modem} jump management
          iifname ${lans} oifname "${wan2.device}" ip saddr ${clients} ip daddr ${wan2.modem} jump management
          iifname "${wifi}" oifname "${wan2.device}" ip saddr ${wifiHosts} ip daddr ${wan2.modem} jump management
          iifname "${wifi}" oifname ${lans} ip saddr ${wan1.modem} ip daddr ${clients} ct state established,related accept
          iifname "${wan2.device}" oifname ${lans} ip saddr ${wan2.modem} ip daddr ${clients} ct state established,related accept
          ip daddr { ${wan1.subnet}, ${wan2.subnet} } drop
          iifname "${wifi}" ip saddr ${wifiHosts} oifname ${lans} ip daddr ${company} accept
          iifname "${wifi}" ip saddr ${wifiHosts} oifname ${wans} ip daddr != ${company} accept
          # Company replies can return directly from .1 to the client.
          iifname ${lans} oifname ${lans} ip saddr ${clients} ip daddr ${company} accept
          iifname ${lans} oifname ${wans} ip saddr ${clients} ip daddr != ${company} accept
          iifname ${wans} oifname ${lans} ip daddr ${clients} ct state established,related accept
        }
        chain postrouting {
          type nat hook postrouting priority srcnat; policy accept;
          iifname ${lans} oifname ${wans} ip saddr ${clients} masquerade
          iifname ${lans} oifname "${wifi}" ip saddr ${clients} ip daddr ${wan1.modem} masquerade
          iifname ${lans} oifname "${wan2.device}" ip saddr ${clients} ip daddr ${wan2.modem} masquerade
          iifname "${wifi}" ip saddr ${wifiHosts} oifname ${wans} masquerade
          iifname "${wifi}" ip saddr ${wifiHosts} oifname ${lans} ip daddr ${company} masquerade
          iifname "${wifi}" ip saddr ${wifiHosts} oifname "${wan2.device}" ip daddr ${wan2.modem} masquerade
        }
      '';
    };

    # The path back to a company source may legitimately use the other NIC.
    firewall.extraReversePathFilterRules = ''
      iifname "${lan1}" ip saddr ${company} ip daddr ${lanAddress} accept
      iifname "${lan2}" ip saddr ${clients} accept
      iifname "${lan2}" ip saddr ${company} ip daddr ${usbAddress} accept
      iifname ${wans} ct state established,related accept
    '';
    firewall.extraInputRules = ''
      iifname { "${lan1}", "${wifi}" } ip protocol igmp accept
      iifname "${lan1}" ip saddr ${clients} udp dport 5353 accept
      iifname "${wifi}" ip saddr ${wifiHosts} udp dport 5353 accept
    '';
    firewall.interfaces =
      lib.genAttrs [ lan1 "tailscale0" ] (_: {
        allowedTCPPorts = [ 22 ];
      })
      // {
        ${wifi}.allowedUDPPorts =
          lib.optional config.systemd.network.networks."10-mobile".networkConfig.DHCPServer
            67;
      };
  };
  services.openssh.openFirewall = lib.mkForce false;
}
