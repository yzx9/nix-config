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

    # Resolve <nixpkgs> through the flake registry.
    nixPath = [
      "nixpkgs=flake:nixpkgs"
    ];

    # Pinning self also includes the configuration repository in the system closure.
    registry.yzx9.flake = inputs.self;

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
