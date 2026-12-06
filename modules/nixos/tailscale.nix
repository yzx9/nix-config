{ config, lib, ... }:

lib.mkIf config.my.tailscale.enable {
  services.tailscale.enable = true;

  systemd.services.tailscaled.environment = lib.mkIf config.my.tailscale.useProxy {
    HTTP_PROXY = config.my.proxy.http;
    HTTPS_PROXY = config.my.proxy.http;
  };
}
