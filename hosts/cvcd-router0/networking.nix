{ lib, ... }:

let
  lan = "enP4p65s0"; # LAN1: campus switch
  wan = "enP3p49s0"; # WAN: China Mobile, DHCPv4
  rescue = "end0"; # LAN2: direct laptop connection
  usb = "campus-usb";
  usbAddress = "10.6.141.253";
  gateway = "10.6.141.1";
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
          iifname "${lan}" oifname { "${usb}", "${lan}" } ip saddr ${clients} ip daddr ${campus} accept
          iifname "${lan}" oifname "${wan}" ip saddr ${clients} ip daddr != ${campus} accept
          iifname "${wan}" oifname "${lan}" ip daddr ${clients} ct state established,related accept
        }
      '';
    };

    # The path back to a campus source may legitimately use the other NIC.
    firewall.extraReversePathFilterRules = ''
      iifname "${lan}" ip saddr ${campus} ip daddr 10.6.141.254 accept
      iifname "${usb}" ip saddr ${campus} ip daddr ${usbAddress} accept
    '';
    firewall.interfaces = lib.genAttrs [ lan rescue "tailscale0" ] (_: {
      allowedTCPPorts = [ 22 ];
    });
  };
  services.openssh.openFirewall = lib.mkForce false;

  # Both campus NICs share one broadcast domain: answer ARP only for the
  # receiving NIC's own address, and don't announce .254 on the USB NIC.
  boot.kernel.sysctl = lib.mergeAttrsList (
    map
      (nic: {
        "net.ipv4.conf.${nic}.arp_ignore" = 1;
        "net.ipv4.conf.${nic}.arp_announce" = 2;
        "net.ipv4.conf.${nic}.rp_filter" = 2;
      })
      [
        lan
        usb
      ]
  );

  systemd.network.links."10-campus-usb" = {
    matchConfig.MACAddress = "9c:69:d3:e2:c6:12";
    linkConfig.Name = usb;
  };

  systemd.network.networks = {
    "10-campus" = {
      matchConfig.Name = lan;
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
      matchConfig.Name = usb;
      linkConfig.RequiredForOnline = false;
      networkConfig.IgnoreCarrierLoss = false;
      addresses = [
        {
          Address = "${usbAddress}/32";
          DuplicateAddressDetection = "ipv4";
        }
      ];
      routes = [
        {
          Destination = campus;
          Gateway = gateway;
          # The /32 avoids a second connected route for the clients' /24.
          GatewayOnLink = true;
          PreferredSource = usbAddress;
          Metric = 50;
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

      # Never send campus traffic over the mobile default if both campus links fail.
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
