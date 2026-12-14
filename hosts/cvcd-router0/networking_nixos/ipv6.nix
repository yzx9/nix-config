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
    systemd.network.networks."10-mobile-ppp-wan1" = {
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
      };
    };

    # Check the PPP lease and default before announcing a router to all of 141.
    systemd.network.config.networkConfig.IPv6Forwarding = advertise;
    systemd.network.networks."10-company" = lib.mkIf advertise {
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
