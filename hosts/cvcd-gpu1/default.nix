inputs:

let
  inherit (import ../_shared.nix) user_yzx;
in
inputs.self.lib.mkHomeConfiguration {
  config.my = {
    hostname = "cvcd-gpu1";
    type = "home-manager";
    system = "x86_64-linux";
    user = user_yzx;

    proxy.httpPublic = "http://10.6.141.234:12345";
  };

  config.features.traits = {
    personal = false;
    dev.enable = true;
  };

  home.imports = [
    ./nex.nix
  ];
}
