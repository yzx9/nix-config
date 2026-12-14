{ lib, ... }:

let
  inherit (import ./_topology.nix) uplinks;
  dns = [
    "223.5.5.5"
    "119.29.29.29"
  ];
in
{
  networking.nameservers = dns;
  boot.kernel.sysctl = lib.concatMapAttrs (_: link: {
    "net.ipv4.conf.${link.device}.send_redirects" = 0;
    "net.ipv4.conf.${link.device}.rp_filter" = 2;
    "net.ipv4.conf.${link.interface}.rp_filter" = 2;
  }) uplinks;

  systemd.network.networks = lib.concatMapAttrs (name: link: {
    "10-mobile-${name}" = {
      matchConfig.Name = link.device;
      linkConfig.RequiredForOnline = false;
      networkConfig = {
        DHCP = "no";
        DHCPServer = true;
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
        IgnoreCarrierLoss = false;
      };
      dhcpServerConfig = {
        PoolOffset = 100;
        PoolSize = 101; # .100–.200 inclusive
        Router = link.gateway;
        DNS = lib.concatStringsSep " " dns;
        BindToInterface = true;
      };
      addresses = [
        {
          Address = "${link.gateway}/24";
          DuplicateAddressDetection = "ipv4";
        }
      ];
    };
    "10-mobile-ppp-${name}" = {
      matchConfig.Name = link.interface;
      linkConfig.Unmanaged = name != "wan1"; # Only WAN1 has a DHCPv6-PD client.
    };
  }) uplinks;
}
