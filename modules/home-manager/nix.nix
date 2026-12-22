{ config, inputs, ... }:

{
  nix.registry.nixpkgs.flake = inputs.nixpkgs;

  home.packages = [
    config.nix.package
  ];
}
