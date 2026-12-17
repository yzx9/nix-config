inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
  pppSecret =
    name:
    let
      file = ../../secrets + "/pppoe-${name}.age";
    in
    inputs.nixpkgs.lib.optional (builtins.pathExists file) {
      age.secrets."pppoe-${name}".file = file;
      systemd.services."pppd-${name}".restartTriggers = [ file ];
    };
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
  ++ pppSecret "wan1"
  ++ pppSecret "wan2";
}
