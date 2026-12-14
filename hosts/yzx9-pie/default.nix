{ nixpkgs, ... }@inputs:

let
  inherit (nixpkgs) lib;
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLabWireless;
in
inputs.self.lib.mkNixosRpiConfiguration {
  dir = ./.;

  config.host = {
    hostname = "yzx9-pie";
    system = "aarch64-linux";
    user = user_yzx9;
  };

  host = {
    networking = lib.mkMerge [
      {
        interfaces.end0.useDHCP = true;
      }

      # Backup static IP configuration for wireless interface
      (mkNetworkingLabWireless {
        interface = "wlan0";
        address = "10.6.141.239";
        # Static routes don't inherit dhcpcd's wireless metric. Prefer wired DHCP.
        routeOptions.metric = "3000";
      })
    ];
  };
}
