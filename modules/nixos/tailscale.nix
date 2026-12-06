{ config, lib, ... }:

lib.mkIf config.my.tailscale.enable {
  services.tailscale.enable = true;

  systemd.services.tailscaled.environment = lib.mkIf config.my.tailscale.useProxy {
    HTTP_PROXY = with config.my.proxy; if http != null then http else httpPublic;
    HTTPS_PROXY = with config.my.proxy; if http != null then http else httpPublic;
  };
}
