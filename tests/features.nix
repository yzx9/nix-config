# Exercise the boundary between shared features and native modules without a host.
nixpkgs:
let
  inherit (nixpkgs) lib;
  # Both the outer and native entry of demo/ must load, but not its helper.
  files = (import ../lib/feature-files.nix lib).discover ./feature-files;
  parts = import ../lib/features.nix { inherit nixpkgs; } [
    {
      host.traits = {
        daily = true;
        dev.enable = true;
        dev.ops.enable = false;
      };
      home.labels = lib.mkBefore [ "first" ];
      system.labels = lib.mkBefore [ "shared" ];
      darwin.labels = [ "mac" ];
    }
    { imports = files.default; }
  ];
  resolve =
    modules:
    (lib.evalModules {
      modules = [
        (nixpkgs.outPath + "/nixos/modules/misc/assertions.nix")
        { options.labels = lib.mkOption { type = lib.types.listOf lib.types.str; }; }
      ]
      ++ modules;
    }).config;

  home = resolve ([ parts.home ] ++ files.home);
  system =
    platform:
    resolve (
      [
        parts.system
        parts.${platform}
      ]
      ++ files.system
      ++ files.${platform}
    );
  linux = system "nixos";
  mac = system "darwin";
  inherit (home) features host;
  override = resolve [
    parts.home
    { features.demo.enable = false; }
  ];
  overrideHost = resolve [
    parts.system
    { host.traits.trusted = true; }
  ];
in
assert !(builtins.tryEval override.features).success;
assert !(builtins.tryEval overrideHost.host).success;
assert builtins.all (c: c.host.traits == host.traits) [
  home
  linux
  mac
];
assert !(features ? host || features ? traits || home ? traits);
assert features == linux.features && features == mac.features;
assert !(features ? home || features ? system || features ? nixos || features ? darwin);
assert host.traits.dev.nix.enable && !host.traits.dev.ops.enable;
assert
  home.labels == [
    "first"
    "home"
  ];
assert
  linux.labels == [
    "shared"
    "linux"
  ];
assert
  mac.labels == [
    "shared"
    "mac"
  ];
true
