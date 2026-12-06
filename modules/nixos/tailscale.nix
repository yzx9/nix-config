{ config, lib, ... }:

lib.mkIf config.my.tailscale.enable {
  services.tailscale.enable = true;
}
