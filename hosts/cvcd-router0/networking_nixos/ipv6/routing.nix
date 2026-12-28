{ lib, pkgs, ... }:

let
  inherit (import ../_topology.nix)
    lan1
    uplinks
    ipv6EcmpTable
    ipv6Subnets
    ;
  downstreamRules =
    dev:
    let
      rule = priority: table: {
        Family = "ipv6";
        IncomingInterface = dev;
        To = "2000::/3";
        Priority = priority + 3 * ipv6Subnets.${dev};
        Table = table;
      };
    in
    [
      ((rule 18110 254) // { FirewallMark = "512/1536"; })
      ((rule 18111 uplinks.wan2.table) // { FirewallMark = "1024/1536"; })
      (rule 18112 ipv6EcmpTable)
    ];

  # PPP negotiation and IPCP belong to pppd. Never start DHCPv6 on the AP.
  pppNetworks = lib.mapAttrs' (
    name: link:
    lib.nameValuePair "10-mobile-ppp-${name}" {
      matchConfig.Name = link.interface;
      linkConfig = {
        ActivationPolicy = "manual";
        RequiredForOnline = false;
      };
      networkConfig = {
        KeepConfiguration = "static";
        DHCP = "ipv6";
        LinkLocalAddressing = "ipv6";
        IPv6AcceptRA = true;
      };
      dhcpV6Config = {
        WithoutRA = "solicit";
        UseDelegatedPrefix = true;
        UseDNS = false;
      }
      # With the default DHCPv6 identity both peers received the same PD.
      // lib.optionalAttrs (name == "wan2") {
        IAID = 2;
        DUIDType = "uuid";
      };
      # Keep WAN2's RA default and DNS out of the ordinary host configuration.
      ipv6AcceptRAConfig = lib.optionalAttrs (name == "wan2") {
        RouteTable = link.table;
        UseDNS = false;
        UseDomains = false;
      };
      routingPolicyRules = lib.optional (name == "wan2") {
        Family = "ipv6";
        OutgoingInterface = link.interface;
        Table = link.table;
        Priority = link.priority;
      };
    }
  ) uplinks;
in
{
  # networkd leaves global forwarding unchanged when an older generation
  # omits IPv6Forwarding. This router must not forward without its filter.
  # On rollback systemd stops the removed unit before reloading nftables.
  systemd.services.cm-ipv6-forwarding = {
    description = "Allow IPv6 forwarding only while the router filter is installed";
    after = [ "nftables.service" ];
    before = [
      "systemd-networkd.service"
      "shutdown.target"
    ];
    bindsTo = [ "nftables.service" ];
    partOf = [ "nftables.service" ];
    conflicts = [ "shutdown.target" ];
    unitConfig.DefaultDependencies = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStartPre = "${pkgs.nftables}/bin/nft list chain ip6 npt6 forward";
      ExecStart = "${pkgs.procps}/bin/sysctl -qw net.ipv6.conf.all.forwarding=1 net.ipv6.conf.default.forwarding=1";
      ExecStopPost = "${pkgs.procps}/bin/sysctl -qw net.ipv6.conf.all.forwarding=0 net.ipv6.conf.default.forwarding=0";
    };
  };

  # Unlike IPv4, IPv6 policy 0 also hashes the per-flow label. Hash only
  # source and destination addresses so reconnects retain the same public IP.
  boot.kernel.sysctl = {
    "net.ipv6.fib_multipath_hash_policy" = 3;
    "net.ipv6.fib_multipath_hash_fields" = 3;
  };
  systemd.network.networks =
    pppNetworks
    // {
      "10-company" = {
        networkConfig.IPv6AcceptRA = false;
        routingPolicyRules = downstreamRules lan1;
      };
    }
    // lib.mapAttrs' (
      name: link:
      lib.nameValuePair "10-mobile-${name}" {
        routingPolicyRules = downstreamRules link.device;
      }
    ) uplinks;
}
