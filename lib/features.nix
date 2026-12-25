{ nixpkgs, ... }@inputs:
modules:

let
  inherit (nixpkgs) lib;
  inherit (import ./feature-files.nix lib) scopes;

  # Merge contributions here, but leave config, pkgs and lib to each target.
  schema.options = lib.genAttrs scopes (
    _:
    lib.mkOption {
      type = lib.types.deferredModule;
      default = { };
    }
  );

  resolved =
    (lib.evalModules {
      specialArgs = { inherit inputs; };
      modules = [
        schema
        ./traits.nix
      ]
      ++ modules;
    }).config;

  # Native modules read the same settings, never the deferred modules themselves.
  settings = {
    features = resolved.features or { };
    inherit (resolved) host;
  };
  shared = {
    options = lib.mapAttrs (
      name: _:
      lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        description = "Resolved ${name} for this host";
      }
    ) settings;
    config = settings;
  };
in
{
  home.imports = [
    shared
    resolved.home
  ];
  system.imports = [
    shared
    resolved.system
  ];
  inherit (settings) features host;
  inherit (resolved) nixos darwin;
}
