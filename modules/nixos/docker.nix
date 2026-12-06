{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.docker;

  proxySettings = {
    "http-proxy" = "127.0.0.1:${toString config.my.proxy.selfHost.httpPort}";
    "no-proxy" = "127.0.0.0/8";
  };
in
lib.mkIf cfg.enable {
  virtualisation.docker = {
    enable = true;

    daemon.settings = {
      firewall-backend = "nftables";
      proxies = lib.mkIf config.my.proxy.selfHost.enable proxySettings;
    };

    rootless = {
      enable = cfg.rootless;
      setSocketVariable = true;
      daemon.settings = proxySettings;
    };
  };

  # Unlike the iptables backend, dockerd needs nft on its service PATH and
  # expects the host to enable forwarding before it creates the default bridge.
  systemd.services.docker.path = [ pkgs.nftables ];
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

  # WARN: Beware that the docker group membership is effectively equivalent to being root!
  users.extraGroups.docker.members = lib.mkIf (!cfg.rootless) [ config.my.user.name ];

  # use `docker run` with `--device nvidia.com/gpu=all`` and not `--gpus all`
  hardware.nvidia-container-toolkit.enable = config.my.nvidia.enable;
}
