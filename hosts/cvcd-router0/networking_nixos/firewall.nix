{ config, lib, ... }:

let
  inherit (import ./_topology.nix)
    lan1
    lan2
    lanAddress
    usbAddress
    usbMark
    company
    clients
    ssdpGroup
    uplinks
    accessPorts
    ;
  links = builtins.attrValues uplinks;
  ifnames = names: "{ ${lib.concatMapStringsSep ", " (name: ''"${name}"'') names} }";
  lans = ifnames [
    lan1
    lan2
  ];
  wans = ifnames (map (link: link.interface) links);
  access = ifnames accessPorts;
  discovery = ifnames ([ lan1 ] ++ accessPorts);
  subnets = "{ ${lib.concatMapStringsSep ", " (link: link.subnet) links} }";

  # Match each address range only on its own physical port.
  onLink =
    field: "{ ${lib.concatMapStringsSep ", " (link: ''"${link.device}" . ${link.${field}}'') links} }";
  fromAccess = "iifname . ip saddr ${onLink "clientRange"}";
  toAccess = "oifname . ip daddr ${onLink "clientRange"}";
  toModem = "oifname . ip daddr ${onLink "modem"}";
  fromLan = "iifname ${lans} ip saddr ${clients}";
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
          iifname ${discovery} ip daddr ${ssdpGroup} udp dport 1900 ip ttl 1 ip ttl set 2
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
          iifname "${lan1}" oifname ${access} ip saddr ${clients} ip daddr ${ssdpGroup} udp dport 1900 accept
          ${fromAccess} oifname "${lan1}" ip daddr ${ssdpGroup} udp dport 1900 accept
          ip daddr 224.0.0.0/4 drop
          # Only directly attached company clients can initiate connections to access hosts.
          ${fromLan} ${toAccess} accept
          ${toAccess} ct state established,related accept
          # The physical Ethernet ports never act as Internet gateways.
          ${fromLan} ${toModem} jump management
          ${fromAccess} ${toModem} jump management
          iifname . ip saddr ${onLink "modem"} oifname ${lans} ip daddr ${clients} ct state established,related accept
          ip daddr ${subnets} drop
          ${fromAccess} oifname ${lans} ip daddr ${company} accept
          ${fromAccess} oifname ${wans} ip daddr != ${company} accept
          # Company replies can return directly from .1 to the client.
          ${fromLan} oifname ${lans} ip daddr ${company} accept
          ${fromLan} oifname ${wans} ip daddr != ${company} accept
          iifname ${wans} oifname ${lans} ip daddr ${clients} ct state established,related accept
        }
        chain postrouting {
          type nat hook postrouting priority srcnat; policy accept;
          ${fromLan} oifname ${wans} masquerade
          ${fromLan} ${toModem} masquerade
          ${fromAccess} oifname ${wans} masquerade
          ${fromAccess} oifname ${lans} ip daddr ${company} masquerade
          ${fromAccess} ${toModem} masquerade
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
      iifname ${discovery} ip protocol igmp accept
      iifname "${lan1}" ip saddr ${clients} udp dport 5353 accept
      ${fromAccess} udp dport 5353 accept
    '';
    firewall.interfaces =
      lib.genAttrs [ lan1 "tailscale0" ] (_: {
        allowedTCPPorts = [ 22 ];
      })
      // lib.concatMapAttrs (name: link: {
        ${link.device}.allowedUDPPorts =
          lib.optional config.systemd.network.networks."10-mobile-${name}".networkConfig.DHCPServer
            67;
      }) uplinks;
  };
  services.openssh.openFirewall = lib.mkForce false;
}
