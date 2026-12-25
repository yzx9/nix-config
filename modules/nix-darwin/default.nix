{ inputs, ... }:

{
  imports = [
    inputs.agenix.darwinModules.default
    inputs.home-manager.darwinModules.home-manager

    ../_shared/nix.nix
    ../_shared/nix-system.nix
    ../_shared/options.nix
  ];
}
