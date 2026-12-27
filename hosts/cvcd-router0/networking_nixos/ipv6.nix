{ lib, ... }:

let
  inherit (import ./_topology.nix) uplinks;
in
{
  # PPP negotiation and IPCP belong to pppd. Never start DHCPv6 on the AP.
  systemd.network.networks = lib.mapAttrs' (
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
}
