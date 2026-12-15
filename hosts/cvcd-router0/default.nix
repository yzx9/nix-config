inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
  wan2Secret = ../../secrets/pppoe-wan2.age;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  config.my = {
    hostname = "cvcd-router0";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;

    host.personal = false;
  };

  host.imports = [
    ./networking.nix
    ./tailscale.nix
  ]
  ++ inputs.nixpkgs.lib.optional (builtins.pathExists wan2Secret) {
    age.secrets.pppoe-wan2.file = wan2Secret;
    systemd.services.pppd-wan2.restartTriggers = [ wan2Secret ];
  };
}
