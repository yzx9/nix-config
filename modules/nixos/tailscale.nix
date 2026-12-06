{
  services.tailscale = {
    enable = true;
    openFirewall = true;
  };

  systemd.services.tailscaled.environment = {
    TS_DEBUG_FIREWALL_MODE = "nftables";
  };
}
