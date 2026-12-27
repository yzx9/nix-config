{
  config,
  inputs,
  lib,
  osConfig,
  pkgs,
  ...
}@args:

# Embedded Home Manager uses the system's Nix configuration and package set.
lib.mkIf (osConfig == null) (
  lib.mkMerge [
    (import ./_common.nix args)
    { nix.registry.nixpkgs.flake = inputs.nixpkgs; }
  ]
)
