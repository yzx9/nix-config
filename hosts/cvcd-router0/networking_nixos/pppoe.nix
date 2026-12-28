{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (import ./_topology.nix) uplinks;
  # Provision each line independently, including during initial setup.
  peers = lib.filterAttrs (name: _: config.age.secrets ? "pppoe-${name}") uplinks;
  # IPv6CP can bring the service up before IPv4, and IPCP can renegotiate
  # without restarting pppd. Install both defaults on every IPv4 up event.
  ipUp =
    name: link:
    pkgs.writeShellScript "${name}-ip-up" ''
      set -eu
      test "$1" = "${link.interface}"
      ${pkgs.iproute2}/bin/ip -4 route replace table ${toString link.table} default dev "$1"
      ${pkgs.iproute2}/bin/ip -4 route replace default dev "$1" metric ${toString link.metric}
    '';
in
{
  age.secrets = lib.filterAttrs (_: secret: builtins.pathExists secret.file) {
    pppoe-wan1.file = ../../../secrets/pppoe-wan1.age;
    pppoe-wan2.file = ../../../secrets/pppoe-wan2.age;
  };

  boot.kernelModules = [ "pppoe" ];
  services.pppd = {
    enable = true;
    peers = lib.mapAttrs (name: link: {
      config = ''
        plugin pppoe.so
        nic-${link.device}
        ifname ${link.interface}
        file ${config.age.secrets."pppoe-${name}".path}
        noauth
        noipdefault
        nodefaultroute
        ip-up-script ${ipUp name link}
        +ipv6
        mtu 1492
        mru 1492
        lcp-echo-interval 10
        lcp-echo-failure 3
      '';
    }) peers;
  };

  systemd.services = lib.mapAttrs' (
    name: _:
    let
      secret = config.age.secrets."pppoe-${name}";
    in
    lib.nameValuePair "pppd-${name}" {
      # Neither peer should hold up network.target or SSH waiting for IPCP.
      before = lib.mkForce [ ];
      after = [ "systemd-networkd.service" ];
      restartTriggers = [ secret.file ];
      unitConfig.ConditionPathExists = secret.path;
      startLimitIntervalSec = 0;
      serviceConfig.RestartSec = lib.mkForce "10s";
    }
  ) peers;
}
