{ lib, ... }:

let
  inherit (import ./topology.nix) uplinks;
  inherit (uplinks) wan1 wan2;
  wifiGateway = "192.168.1.254";
  dns = [
    "223.5.5.5"
    "119.29.29.29"
  ];
in
{
  networking.nameservers = dns;
  boot.kernel.sysctl = {
    "net.ipv4.conf.${wan1.device}.send_redirects" = 0;
    "net.ipv4.conf.${wan1.device}.rp_filter" = 2;
    "net.ipv4.conf.${wan1.interface}.rp_filter" = 2;
    "net.ipv4.conf.${wan2.interface}.rp_filter" = 2;
  };

  systemd.network.networks = {
    "10-mobile" = {
      matchConfig.Name = wan1.device;
      linkConfig.RequiredForOnline = false;
      networkConfig = {
        DHCP = "no";
        DHCPServer = true;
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
    };

    "10-mobile-modem" = {
      matchConfig.Name = wan2.device;
      linkConfig.RequiredForOnline = false;
      address = [ "192.168.2.2/24" ];
      networkConfig = {
        DHCP = "no";
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };

    "10-mobile-ppp" = {
      matchConfig.Name = "${wan1.interface} ${wan2.interface}";
      linkConfig.Unmanaged = true;
    };
  };
}
