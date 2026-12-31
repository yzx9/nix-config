inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLab;
in
inputs.self.lib.mkNixosConfiguration {
  dir = ./.;

  config.host = {
    hostname = "sirocco";
    system = "x86_64-linux";
    user = user_yzx9;
  };

  config.features = {
    proxy.selfHost.enable = true;
    nvidia.enable = true;
  };

  host = {
    networking = mkNetworkingLab {
      interface = "enp2s0";
      address = "10.6.141.237";
    };
  };
}
