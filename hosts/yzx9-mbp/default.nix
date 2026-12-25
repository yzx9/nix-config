inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkDarwinConfiguration {
  config.my = {
    hostname = "yzx9-mbp";
    type = "nix-darwin";
    system = "aarch64-darwin";
    user = user_yzx9;

    proxy.selfHost = {
      enable = true;
      public = true;
    };
  };

  config.features = {
    traits = {
      trusted = true;
      daily = true;
      gui = true;
      dev.enable = true;
    };

    docker.enable = true;
  };

  host.imports = [
    ./distributed-builds.nix
  ];
}
