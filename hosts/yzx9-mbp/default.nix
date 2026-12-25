inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkDarwinConfiguration {
  config.host = {
    hostname = "yzx9-mbp";
    system = "aarch64-darwin";
    user = user_yzx9;

    traits = {
      trusted = true;
      daily = true;
      gui = true;
      dev.enable = true;
    };
  };

  config.features = {
    proxy.selfHost = {
      enable = true;
      public = true;
    };

    docker.enable = true;
  };

  host.imports = [
    ./distributed-builds.nix
  ];
}
