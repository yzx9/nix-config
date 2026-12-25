{ config, lib, ... }:

{
  options.features.tailscale.enable = lib.mkEnableOption "Tailscale" // {
    default = true;
  };

  config = lib.mkIf config.features.tailscale.enable {
    system.services.tailscale.enable = true;

    nixos = {
      services.tailscale.openFirewall = true;
      systemd.services.tailscaled.environment.TS_DEBUG_FIREWALL_MODE = "nftables";
    };
  };
}
