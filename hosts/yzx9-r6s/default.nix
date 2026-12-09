inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  config.my = {
    hostname = "yzx9-r6s";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;

    proxy.httpPublic = "http://10.6.141.234:12345";
    tailscale = {
      enable = true;
      useProxy = true;
    };
  };

  host.imports = [
    ./cage.nix
    ./networking.nix
  ];
}
