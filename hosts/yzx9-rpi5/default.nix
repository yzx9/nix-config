inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLab;
in
inputs.self.lib.mkNixosRpiConfiguration {
  dir = ./.;

  config.host = {
    hostname = "yzx9-rpi5";
    system = "aarch64-linux";
    user = user_yzx9;
  };

  config.features = {
    proxy.selfHost = {
      enable = true;
      public = true;
    };
  };

  host = {
    networking = mkNetworkingLab {
      interface = "end0";
      address = "10.6.141.234";
    };
  };
}
