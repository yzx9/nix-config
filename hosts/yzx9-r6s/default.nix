inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  config.host = {
    hostname = "yzx9-r6s";
    system = "aarch64-linux";
    user = user_yzx9;
  };

  config.features = {
    proxy.httpPublic = "http://10.6.141.234:12345";
  };

  host.imports = [
    ./cage.nix
    ./networking.nix
  ];
}
