{ lib, ... }:

{
  options.features.nixpkgs = {
    allowUnfreePackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of unfree package names to allow";
    };

    permittedInsecurePackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of insecure package names to permit";
    };
  };

  # Share the base policy with standalone flake packages.
  config.features.nixpkgs = import ../modules/_shared/nixpkgs-config.nix;
}
