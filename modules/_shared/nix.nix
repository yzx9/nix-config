{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:

{
  # Nix
  nix = {
    enable = true;

    # Auto upgrade nix package and the daemon service.
    package = pkgs.nix;

    # do garbage collection weekly to keep disk usage low
    gc = {
      automatic = lib.mkDefault true;
      options = lib.mkDefault "--delete-older-than 7d";
    };

    settings = {
      # Enable flakes globally
      experimental-features = [
        "nix-command"
        "flakes"
      ];

      substituters = [
        # Query the mirror first
        "https://mirrors.ustc.edu.cn/nix-channels/store"
        "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store"
        "https://cache.nixos.org"

        # "https://nix-community.cachix.org"
        "https://yzx9.cachix.org"
      ];

      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        # "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "yzx9.cachix.org-1:h2efDUniPK7YZAKoWZUbKH9nnxsawcKXqRjAYGkNwig="
      ];

      builders-use-substitutes = true;

      trusted-users = [
        "root"
        config.my.user.name
      ];
    };
  };

  nixpkgs = {
    # Nixpkgs overlays
    overlays = [
      inputs.self.overlays.default
    ];

    config = {
      # Share the package policy with standalone packages and Home Manager.
      allowUnfreePackages = config.my.allowUnfreePredicate;

      # Allow insecure packages. Wired here because this is the only `_shared`
      # module imported by home-manager too, so insecure packages are permitted
      # in every evaluation context.
      permittedInsecurePackages = config.my.permittedInsecurePackages;
    };
  };

  my =
    let
      nixpkgs-config = (import ./nixpkgs-config.nix);
    in
    {
      allowUnfreePredicate = nixpkgs-config.allowUnfreePackages;
      permittedInsecurePackages = nixpkgs-config.permittedInsecurePackages;
    };
}
