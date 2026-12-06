{
  services.tailscale.enable = true;

  systemd.services.tailscaled.environment = {
    TS_DEBUG_FIREWALL_MODE = "nftables";
  };
}
