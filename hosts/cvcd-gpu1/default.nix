inputs:

let
  inherit (import ../_shared.nix) user_yzx;
in
inputs.self.lib.mkHomeConfiguration {
  config.host = {
    hostname = "cvcd-gpu1";
    system = "x86_64-linux";
    user = user_yzx;

    traits = {
      personal = false;
      dev.enable = true;
    };
  };

  config.features = {
    proxy.httpPublic = "http://10.6.141.234:12345";
  };

  home.imports = [
    ./nex.nix
  ];
}
