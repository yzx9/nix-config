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
  ip = "${pkgs.iproute2}/bin/ip -4";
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
        ${if name == "wan1" then "+ipv6" else "noipv6"}
        mtu 1492
        mru 1492
        lcp-echo-interval 10
        lcp-echo-failure 3
      '';
    }) peers;
  };

  systemd.services = lib.mapAttrs' (
    name: link:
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
      serviceConfig = {
        RestartSec = lib.mkForce "10s";
        # up_sdnotify fires on the first NCP. On WAN1 IPv6CP can beat IPCP.
        ExecStartPost =
          lib.optional (name == "wan1") (
            pkgs.writeShellScript "wait-wan1-ipcp" ''
              for _ in {1..100}; do
                if [[ -n "$(${ip} -o addr show dev ${link.interface} scope global)" ]]; then
                  exit 0
                fi
                ${pkgs.coreutils}/bin/sleep 0.1
              done
              echo 'Timed out waiting for WAN1 IPCP' >&2
              exit 1
            ''
          )
          ++ [
            "${ip} route replace table ${toString link.table} default dev ${link.interface}"
            "${ip} route replace default dev ${link.interface} metric ${toString link.metric}"
          ];
      };
    }
  ) peers;
}
