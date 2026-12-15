{ lib, pkgs, ... }:

let
  credentials = "/run/agenix/pppoe-wan2";
in
{
  boot.kernelModules = [ "pppoe" ];

  systemd.network.networks = {
    "10-mobile-modem" = {
      matchConfig.Name = "end0"; # Case LAN2: bridged China Mobile modem
      linkConfig.RequiredForOnline = false;
      address = [ "192.168.2.2/24" ];
      networkConfig = {
        DHCP = "no";
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };

    "10-mobile-ppp" = {
      matchConfig.Name = "ppp-wan2";
      linkConfig.Unmanaged = true;
    };
  };

  services.pppd = {
    enable = true;
    peers.wan2.config = ''
      plugin pppoe.so
      nic-end0
      ifname ppp-wan2
      file ${credentials}
      noauth
      noipdefault
      nodefaultroute
      noipv6
      mtu 1492
      mru 1492
      lcp-echo-interval 10
      lcp-echo-failure 3
    '';
  };

  # The stock peer waits for IPCP before network.target. A disconnected
  # secondary WAN must not hold up WAN1 or SSH during boot.
  systemd.services.pppd-wan2 = {
    before = lib.mkForce [ ];
    after = [ "systemd-networkd.service" ];
    unitConfig.ConditionPathExists = credentials;
    startLimitIntervalSec = 0;
    serviceConfig = {
      RestartSec = lib.mkForce "10s";
      # up_sdnotify signals IPCP completion. The kernel removes the route
      # with the PPP device; only cm-ecmp installs a WAN2 default in main.
      ExecStartPost = "${pkgs.iproute2}/bin/ip -4 route replace table 10002 default dev ppp-wan2";
    };
  };
}
