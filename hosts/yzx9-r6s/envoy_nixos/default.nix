{
  config,
  lib,
  pkgs,
  ...
}:

let
  ts = config.services.tailscale;
  cfg = config.services.envoy;
  secret = ../../../secrets/dot-oauth.age;
  hasDot = builtins.pathExists secret;
  port = 30694;
  servers = lib.optionalAttrs hasDot {
    dot = {
      url = "https://dot.mindreset.tech/api/assistant/mcp";
      oauth = {
        tokenEndpoint = "https://dot.mindreset.tech/api/authV2/oauth2/token";
        clientSecretBasic = true;
        tokenFetchRetryInterval = "60s";
        credentialsFile = config.age.secrets.dot-oauth.path;
        scopes = [
          "dot.devices:read"
          "dot.device.status:read"
          "dot.device.tasks:read"
          "dot.device.settings:read"
          "dot.device.settings:write"
          "dot.device.content:write"
          "dot.device.tasks:write"
        ];
      };
    };
  };
  mcp = pkgs.callPackage ./_mcp.nix {
    inherit servers port;
    envoy = cfg.package;
  };
in
lib.mkIf (servers != { }) {
  age.secrets.dot-oauth = lib.mkIf hasDot { file = secret; };
  assertions = [
    {
      assertion = ts.enable && ts.interfaceName != "userspace-networking";
      message = "The Envoy MCP listener requires a Tailscale interface.";
    }
  ];
  networking.firewall.interfaces.${ts.interfaceName}.allowedTCPPorts = [ port ];

  services.envoy = {
    enable = true;
    settings = mcp.settings;
  };

  systemd.services.envoy = {
    wants = [ "tailscaled.service" ];
    after = [ "tailscaled.service" ];
    restartTriggers = lib.optional hasDot secret;
    preStart = ''
      # Pin yzx9-ws by stable node ID. Never fall back to a DNS lookup.
      addresses="$(${lib.getExe ts.package} status --json | ${lib.getExe pkgs.jq} -er \
        --arg peer npt7wdzEt521CNTRL -f ${./_addresses.jq})"
      read -r local_ip peer_ip <<< "$addresses"
      # Fail closed while tailscaled is still acquiring its address or peer map.
      for ip in "$local_ip" "$peer_ip"; do
        if ! [[ $ip =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+$ ]]; then
          echo "Missing Tailscale IPv4 address" >&2
          exit 1
        fi
      done
      ${mcp.render cfg.settings} "$local_ip" "$peer_ip"
    '';
    serviceConfig = {
      # The native unit's static -c path cannot contain runtime addresses and credentials.
      ExecStart = lib.mkForce mcp.command;
      RuntimeDirectory = "envoy";
      RuntimeDirectoryMode = "0700";
      WorkingDirectory = "/run/envoy";
      LoadCredential = mcp.credentials;
      Restart = lib.mkForce "on-failure";
      RestartSec = "15s";
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };
}
