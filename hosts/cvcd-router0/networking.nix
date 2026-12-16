{ config, lib, ... }:

let
  lan1 = "enP4p65s0"; # Case LAN1: campus clients
  lan2 = "campus-usb"; # Second client gateway on the same campus LAN
  lans = ''{ "${lan1}", "${lan2}" }'';
  usbTable = 10153;
  usbMark = "256"; # One bit outside Tailscale's 0xff0000 mask.
  wan1 = "enP3p49s0"; # Shared with the Wi-Fi AP and routed modem 1
  wifiGateway = "192.168.1.254";
  wifiHosts = "192.168.1.2-192.168.1.253"; # Exclude the modem and our own gateway
  modem1 = "192.168.1.1";
  dns = [
    "223.5.5.5"
    "119.29.29.29"
  ];
  wan2 = "ppp-wan2"; # China Mobile 2, PPPoE over end0
  modem = "192.168.2.1";
  usbAddress = "10.6.141.253";
  gateway = "10.6.141.1";
  clients = "10.6.141.0/24";
  campus = "10.6.0.0/16";
in
{
  imports = [
    ./wan2.nix
    ./ecmp.nix
  ];

  networking = {
    useNetworkd = true;
    useDHCP = false;
    nameservers = dns; # No DNS lease from modem 1 once the R6S is the gateway.

    nftables.enable = true;
    nftables.tables.campus-forward = {
      family = "ip";
      content = ''
        # The main table returns client traffic via .254. Remember flows arriving
        # on .253 and restore just our bit before the reply's routing decision.
        chain prerouting {
          type filter hook prerouting priority mangle; policy accept;
          iifname "${lan2}" ip saddr ${clients} ct direction original ct state new ct mark set ct mark | ${usbMark}
          ct direction reply ct mark & ${usbMark} != 0 meta mark set meta mark | ${usbMark}
        }
        chain modem2 {
          tcp dport { 80, 443 } accept
          icmp type echo-request accept
        }
        chain forward {
          type filter hook forward priority filter; policy drop;
          # Reach the modem directly, never via a mobile default route.
          iifname ${lans} oifname "end0" ip saddr ${clients} ip daddr ${modem} jump modem2
          iifname "${wan1}" oifname "end0" ip saddr ${wifiHosts} ip daddr ${modem} jump modem2
          iifname "end0" oifname ${lans} ip saddr ${modem} ip daddr ${clients} ct state established,related accept
          ip daddr 192.168.2.0/24 drop
          # PPPoE MTU 1492 minus IPv4/TCP headers; never raise a smaller MSS.
          oifname "${wan2}" tcp flags & syn == syn tcp option maxseg size > 1452 tcp option maxseg size set 1452
          iifname "${wan2}" tcp flags & syn == syn tcp option maxseg size > 1452 tcp option maxseg size set 1452
          # Wi-Fi shares WAN1's wire. Only replies may be forwarded back to stations.
          oifname "${wan1}" ip daddr ${wifiHosts} ct state established,related accept
          ip daddr ${wifiHosts} drop
          iifname "${wan1}" ip saddr ${wifiHosts} oifname ${lans} ip daddr ${campus} accept
          iifname "${wan1}" ip saddr ${wifiHosts} oifname { "${wan1}", "${wan2}" } ip daddr != ${campus} accept
          # Campus replies can return directly from .1 to the client.
          iifname ${lans} oifname ${lans} ip saddr ${clients} ip daddr ${campus} accept
          iifname ${lans} oifname { "${wan1}", "${wan2}" } ip saddr ${clients} ip daddr != ${campus} accept
          iifname { "${wan1}", "${wan2}" } oifname ${lans} ip daddr ${clients} ct state established,related accept
        }
        chain postrouting {
          type nat hook postrouting priority srcnat; policy accept;
          iifname ${lans} oifname { "${wan1}", "${wan2}" } ip saddr ${clients} masquerade
          iifname ${lans} oifname "end0" ip saddr ${clients} ip daddr ${modem} masquerade
          # Include same-interface WAN1 forwarding: modem 1 must return via .254.
          iifname "${wan1}" ip saddr ${wifiHosts} oifname { "${wan1}", "${wan2}" } masquerade
          iifname "${wan1}" ip saddr ${wifiHosts} oifname ${lans} ip daddr ${campus} masquerade
          iifname "${wan1}" ip saddr ${wifiHosts} oifname "end0" ip daddr ${modem} masquerade
        }
      '';
    };

    # The path back to a campus source may legitimately use the other NIC.
    firewall.extraReversePathFilterRules = ''
      iifname "${lan1}" ip saddr ${campus} ip daddr 10.6.141.254 accept
      iifname "${lan2}" ip saddr ${clients} accept
      iifname "${lan2}" ip saddr ${campus} ip daddr ${usbAddress} accept
      iifname { "${wan1}", "${wan2}" } ct state established,related accept
    '';
    firewall.interfaces =
      lib.genAttrs [ lan1 "tailscale0" ] (_: {
        allowedTCPPorts = [ 22 ];
      })
      // {
        ${wan1}.allowedUDPPorts =
          lib.optional config.systemd.network.networks."10-mobile".networkConfig.DHCPServer
            67;
      };
  };
  services.openssh.openFirewall = lib.mkForce false;

  # Both campus NICs share one broadcast domain: answer ARP only for the
  # receiving NIC's own address, and don't announce .254 on the USB NIC.
  boot.kernel.sysctl =
    lib.mergeAttrsList (
      map
        (nic: {
          "net.ipv4.conf.${nic}.arp_ignore" = 1;
          "net.ipv4.conf.${nic}.arp_announce" = 2;
          "net.ipv4.conf.${nic}.rp_filter" = 2;
          "net.ipv4.conf.${nic}.send_redirects" = 0;
        })
        [
          lan1
          lan2
        ]
    )
    // {
      "net.ipv4.ip_forward" = 1;
      # Same-port forwarding to .1 must not redirect clients away from their gateway.
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.fib_multipath_hash_policy" = 0; # Hash the L3 address pair, not TCP/UDP ports.
      "net.ipv4.conf.${wan1}.send_redirects" = 0;
      "net.ipv4.conf.${wan1}.rp_filter" = 2;
      "net.ipv4.conf.${wan2}.rp_filter" = 2;
    };

  systemd.network.links."10-campus-usb" = {
    matchConfig.MACAddress = "9c:69:d3:e2:c6:12";
    linkConfig.Name = lan2;
  };

  systemd.network.networks = {
    "10-campus" = {
      matchConfig.Name = lan1;
      address = [ "10.6.141.254/24" ];
      routes = [
        {
          Destination = campus;
          Gateway = gateway;
          Metric = 200;
        }
      ];
    };

    "10-campus-usb" = {
      matchConfig.Name = lan2;
      linkConfig.RequiredForOnline = false;
      networkConfig.IgnoreCarrierLoss = false;
      addresses = [
        {
          Address = "${usbAddress}/32";
          DuplicateAddressDetection = "ipv4";
        }
      ];
      # Only campus destinations use these routes. Both gateways still use
      # the same WAN ECMP default for Internet traffic.
      routes =
        let
          direct = {
            Destination = clients;
            Scope = "link";
            PreferredSource = usbAddress;
          };
          upstream = {
            Destination = campus;
            Gateway = gateway;
            GatewayOnLink = true;
            PreferredSource = usbAddress;
          };
        in
        [
          (direct // { Table = usbTable; })
          (upstream // { Table = usbTable; })
          # Keep the main table usable if the .254 link is unplugged.
          (direct // { Metric = 300; })
          (upstream // { Metric = 300; })
        ];
      routingPolicyRules = [
        {
          IncomingInterface = lan2;
          To = campus;
          Table = usbTable;
          Priority = 18050;
        }
        {
          FirewallMark = "${usbMark}/${usbMark}";
          To = clients;
          Table = usbTable;
          Priority = 18051;
        }
        {
          From = "${usbAddress}/32";
          To = campus;
          Table = usbTable;
          Priority = 18052;
        }
      ];
    };

    "10-mobile" = {
      matchConfig.Name = wan1;
      linkConfig.RequiredForOnline = false;
      networkConfig = {
        DHCP = "no";
        # Enable only after disabling DHCP on modem 1 and the AP.
        DHCPServer = false;
        IPv6AcceptRA = false;
        IgnoreCarrierLoss = false;
      };
      dhcpServerConfig = {
        PoolOffset = 100;
        PoolSize = 101; # 192.168.1.100–200 inclusive
        Router = wifiGateway;
        DNS = lib.concatStringsSep " " dns;
        BindToInterface = true;
      };
      addresses = [
        {
          Address = "${wifiGateway}/24";
          DuplicateAddressDetection = "ipv4";
        }
      ];
      # Independent fallback when PPP is down or the ECMP timer is stopped.
      routes = [
        {
          Gateway = modem1;
          Metric = 1024;
          PreferredSource = wifiGateway;
        }
        {
          Gateway = modem1;
          Table = 10001;
          GatewayOnLink = true;
          PreferredSource = wifiGateway;
        }
      ];
    };

    "10-cm-guard" = {
      matchConfig.Name = "lo";
      linkConfig.RequiredForOnline = false;
      networkConfig.ConfigureWithoutCarrier = true;
      routes = [
        {
          Destination = campus;
          Type = "unreachable";
          Metric = 32760;
        }
        {
          Destination = "192.168.1.0/24";
          Type = "unreachable";
          Metric = 32760;
        }
        {
          Destination = "192.168.2.0/24";
          Type = "unreachable";
          Metric = 32760;
        }
      ];
    };
  };
}
