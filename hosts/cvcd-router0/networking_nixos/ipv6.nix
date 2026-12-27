{ config, lib, ... }:

let
  inherit (import ./_topology.nix) lan1 uplinks;
  upstream = uplinks.wan1.interface;
  advertise = config.services.cvcd-router.advertiseIPv6;
in
{
  options.services.cvcd-router.advertiseIPv6 = lib.mkEnableOption "advertising the WAN1 delegated prefix on the shared company LAN";

  config = {
    # PPP negotiation and IPCP belong to pppd. Never start DHCPv6 on the AP.
    systemd.network.networks =
      lib.mapAttrs' (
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
          # Only locally bound probes may select WAN2. Do not install its RA
          # default or DNS in the host's ordinary routing/resolver configuration.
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
      ) uplinks
      // {
        "10-company" = lib.mkIf advertise {
          networkConfig = {
            DHCPPrefixDelegation = true;
            IPv6SendRA = true;
            IPv6AcceptRA = false;
          };
          dhcpPrefixDelegationConfig = {
            UplinkInterface = upstream;
            SubnetId = 0;
          };
          ipv6SendRAConfig = {
            RouterPreference = "low";
            EmitDNS = false;
            EmitDomains = false;
          };
        };
      };

    # Check the PPP lease and default before announcing a router to all of 141.
    systemd.network.config.networkConfig.IPv6Forwarding = advertise;
    networking.nftables.tables.mobile6-forward = lib.mkIf advertise {
      family = "ip6";
      content = ''
        chain forward {
          type filter hook forward priority filter; policy drop;
          ct state invalid drop
          # PPPoE MTU 1492 minus IPv6 and TCP headers. Do not raise a smaller MSS.
          oifname "${upstream}" tcp flags & syn == syn tcp option maxseg size > 1432 tcp option maxseg size set 1432
          iifname "${upstream}" tcp flags & syn == syn tcp option maxseg size > 1432 tcp option maxseg size set 1432
          iifname "${lan1}" oifname "${upstream}" ip6 saddr 2000::/3 fib saddr oifname "${lan1}" accept
          iifname "${upstream}" oifname "${lan1}" ct state established,related accept
        }
      '';
    };
  };
}
