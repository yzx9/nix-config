inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLabWireless;
  wifi = mkNetworkingLabWireless "wlan0" "10.6.141.239";
in
inputs.self.lib.mkNixosRpiConfiguration {
  config.my = {
    hostname = "yzx9-pie";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;
  };

  host = {
    imports = [
      ./hardware-configuration.nix
    ];

    networking = wifi // {
      useDHCP = false;
      interfaces = wifi.interfaces // {
        end0.useDHCP = true;
      };
    };
  };
}
