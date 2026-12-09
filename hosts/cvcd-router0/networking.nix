{ lib, ... }:

let
  lan = "enP4p65s0"; # LAN1: campus switch
  wan = "enP3p49s0"; # WAN: China Mobile, DHCPv4
  rescue = "end0"; # LAN2: direct laptop connection
  clients = "10.6.141.0/24";
  campus = "10.6.0.0/16";
in
{
  networking = {
    useNetworkd = true;
    useDHCP = false;

    nat = {
      enable = true;
      internalInterfaces = [ lan ];
      externalInterface = wan;
    };

    nftables.enable = true;
    nftables.tables.campus-forward = {
      family = "ip";
      content = ''
        chain forward {
          type filter hook forward priority filter; policy drop;
          # Campus replies can return directly from .1 to the client.
          iifname "${lan}" oifname "${lan}" ip saddr ${clients} ip daddr ${campus} accept
          iifname "${lan}" oifname "${wan}" ip saddr ${clients} ip daddr != ${campus} accept
          iifname "${wan}" oifname "${lan}" ip daddr ${clients} ct state established,related accept
        }
      '';
    };

    firewall.interfaces = lib.genAttrs [ lan rescue "tailscale0" ] (_: {
      allowedTCPPorts = [ 22 ];
    });
  };
  services.openssh.openFirewall = lib.mkForce false;

  systemd.network.networks = {
    "10-campus" = {
      matchConfig.Name = lan;
      address = [ "10.6.141.254/24" ];
      routes = [
        {
          Destination = campus;
          Gateway = "10.6.141.1";
        }
      ];
    };

    "10-mobile" = {
      matchConfig.Name = wan;
      networkConfig.DHCP = "ipv4";

      dhcpV4Config = {
        UseRoutes = false;
        UseGateway = true;
      };

      # Never send campus traffic over the mobile default if LAN1 goes down.
      routes = [
        {
          Destination = campus;
          Type = "unreachable";
          Metric = 32760;
        }
      ];
    };

    "10-rescue" = {
      matchConfig.Name = rescue;
      linkConfig.RequiredForOnline = false;
      address = [ "192.168.77.1/24" ];
    };
  };
}
