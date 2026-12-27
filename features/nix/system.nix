{
  config,
  inputs,
  lib,
  pkgs,
  ...
}@args:

# Merge at the same depth as other system settings to preserve cache order.
lib.mkMerge [
  (import ./_common.nix args)
  {
    # Custom NIX_PATH and flake registry
    # https://nixos-and-flakes.thiscute.world/best-practices/nix-path-and-flake-registry

    # Nix
    nix = {
      # remove nix-channel related tools & configs, we use flakes instead.
      channel.enable = false;

      settings = {
        builders-use-substitutes = true;

        trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          # "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
          "yzx9.cachix.org-1:h2efDUniPK7YZAKoWZUbKH9nnxsawcKXqRjAYGkNwig="
        ];

        trusted-users = [
          "root"
          config.host.user.name
        ];
      };
    };

    # Make `nix run nixpkgs#nixpkgs` use the same nixpkgs as the one used by
    # this flake. This is set automatically by nixpkgs.lib.nixosSystem, but we
    # need to override it here since we are using different nixpkgs for system
    # and application in some case (e.g. rpi)
    nixpkgs.flake.source = lib.mkForce inputs.nixpkgs;
  }
]
