{ config, lib, ... }:

let
  cfg = config.features.docker;
in
{
  options.features.docker = {
    enable = lib.mkEnableOption "Docker";

    rootless = lib.mkEnableOption "rootless Docker" // {
      default = true;
    };
  };

  config = lib.mkIf cfg.enable {
    nixos =
      { config, pkgs, ... }:
      let
        proxy = config.features.proxy.selfHost;
        proxies = lib.mkIf proxy.enable {
          "http-proxy" = "127.0.0.1:${toString proxy.httpPort}";
          "no-proxy" = "127.0.0.0/8";
        };
      in
      {
        virtualisation.docker = {
          enable = true;

          daemon.settings = {
            firewall-backend = "nftables";
            inherit proxies;
          };

          rootless = {
            enable = cfg.rootless;
            setSocketVariable = true;
            daemon.settings = { inherit proxies; };
          };
        };

        # Unlike the iptables backend, dockerd needs nft on its service PATH and
        # expects the host to enable forwarding before it creates the default bridge.
        systemd.services.docker.path = [ pkgs.nftables ];
        boot.kernel.sysctl."net.ipv4.ip_forward" = 1;

        # Docker group membership is effectively equivalent to being root.
        users.extraGroups.docker.members = lib.mkIf (!cfg.rootless) [ config.host.user.name ];

        # Use `docker run --device nvidia.com/gpu=all` instead of `--gpus all`.
        hardware.nvidia-container-toolkit.enable = config.features.nvidia.enable or false;
      };

    darwin = {
      # nixpkgs docker was broken, see: https://github.com/nix-darwin/nix-darwin/issues/112
      # homebrew.casks = [ "docker" ];
    };
  };
}
