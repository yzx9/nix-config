{ nixpkgs, ... }@inputs:
modules:

let
  inherit (nixpkgs) lib;
  scopes = [
    "home"
    "system"
    "nixos"
    "darwin"
  ];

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
  shared = {
    options.features = lib.mkOption {
      type = lib.types.raw;
      readOnly = true;
      description = "Resolved feature settings for this host";
    };
    config.features = resolved.features;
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
  inherit (resolved) nixos darwin;
}
