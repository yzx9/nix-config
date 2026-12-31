inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  dir = ./.;

  config.host = {
    hostname = "stratus";
    system = "aarch64-linux";
    user = user_yzx9;
  };

  config.features = {
    proxy.httpPublic = "http://10.6.141.234:12345";
  };
}
