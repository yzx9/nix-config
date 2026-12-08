{
  config,
  inputs,
  lib,
  ...
}:

{
  # Custom NIX_PATH and flake registry
  # https://nixos-and-flakes.thiscute.world/best-practices/nix-path-and-flake-registry

  # Make `nix run nixpkgs#nixpkgs` use the same nixpkgs as the one used by
  # this flake. This is set automatically by nixpkgs.lib.nixosSystem, but we
  # need to override it here since we are using different nixpkgs for system
  # and application in some case (e.g. rpi)
  nixpkgs.flake.source = lib.mkForce inputs.nixpkgs;

  # remove nix-channel related tools & configs, we use flakes instead.
  nix.channel.enable = false;

  # Pinning self also includes the configuration repository in the system closure.
  nix.registry = lib.mkIf config.my.host.personal { yzx9.flake = inputs.self; };
}
