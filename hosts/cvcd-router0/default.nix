inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  config.my = {
    hostname = "cvcd-router0";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;
  };

  config.features.traits.personal = false;

  host.imports = [
    ./networking
    ./networking/irq-affinity.nix
    ./tailscale.nix
  ];
}
