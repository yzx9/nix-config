{ lib, pkgs, ... }:

let
  links = {
    wan1 = {
      device = "enP3p49s0";
      table = 10001;
      metric = 501;
    };
    wan2 = {
      device = "end0";
      table = 10002;
      metric = 502;
    };
  };
  credentials = name: "/run/agenix/pppoe-${name}";
  ip = "${pkgs.iproute2}/bin/ip -4";
in
{
  boot.kernelModules = [ "pppoe" ];

  systemd.network.networks = {
    "10-mobile-modem" = {
      matchConfig.Name = links.wan2.device;
      linkConfig.RequiredForOnline = false;
      address = [ "192.168.2.2/24" ];
      networkConfig = {
        DHCP = "no";
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };

    "10-mobile-ppp" = {
      matchConfig.Name = "ppp-wan1 ppp-wan2";
      linkConfig.Unmanaged = true;
    };
  };

  services.pppd = {
    enable = true;
    peers = lib.mapAttrs (name: link: {
      config = ''
        plugin pppoe.so
        nic-${link.device}
        ifname ppp-${name}
        file ${credentials name}
        noauth
        noipdefault
        nodefaultroute
        noipv6
        mtu 1492
        mru 1492
        lcp-echo-interval 10
        lcp-echo-failure 3
      '';
    }) links;
  };

  systemd.services = lib.mapAttrs' (
    name: link:
    lib.nameValuePair "pppd-${name}" {
      # Neither peer should hold up network.target or SSH waiting for IPCP.
      before = lib.mkForce [ ];
      after = [ "systemd-networkd.service" ];
      unitConfig.ConditionPathExists = credentials name;
      startLimitIntervalSec = 0;
      serviceConfig = {
        RestartSec = lib.mkForce "10s";
        # up_sdnotify signals IPCP completion. Address routes by device because
        # the ISP can assign the same peer to both sessions. On disconnect the
        # kernel removes both routes; the other session's fallback remains.
        ExecStartPost = [
          "${ip} route replace table ${toString link.table} default dev ppp-${name}"
          "${ip} route replace default dev ppp-${name} metric ${toString link.metric}"
        ];
      };
    }
  ) links;
}
