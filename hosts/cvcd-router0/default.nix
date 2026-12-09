inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLab;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  config.my = {
    hostname = "cvcd-router0";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;

    host.personal = false;

    tailscale = {
      enable = true;
      useProxy = true;
    };
  };

  host = {
    # LAN2 is the native 1 GbE MAC, not either of the PCIe RTL8125 ports.
    systemd.network.links."10-r6s-management" = {
      matchConfig.Path = "platform-*fe1c0000.ethernet";
      linkConfig.Name = "mgmt0";
    };

    networking = (mkNetworkingLab "mgmt0" "10.6.141.254");
  };
}
