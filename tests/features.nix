# Exercise the boundary between shared features and native modules without a host.
nixpkgs:
let
  inherit (nixpkgs) lib;
  # Recurse even alongside default.nix, skipping private files and subtrees.
  files = (import ../lib/feature-files.nix lib).discover ./feature-files;
  evalFeatures = import ../lib/features.nix { inherit nixpkgs; };
  parts = evalFeatures [
    {
      host.hostname = "test";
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

  nvidia =
    settings:
    evalFeatures [
      ../features/nixpkgs.nix
      ../features/nvidia.nix
      { features = settings; }
    ];
  acceptsDarwinNvidia =
    settings:
    let
      target = nvidia settings;
    in
    (builtins.tryEval
      (resolve [
        target.system
        target.darwin
      ]).features
    ).success;

  # Resolve the native driver module without forcing the Darwin-only error.
  enabled = nvidia { nvidia.enable = true; };
  nixos =
    (lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        enabled.system
        enabled.nixos
        {
          nixpkgs.config = enabled.features.nixpkgs;
          hardware.nvidia.branch = "beta";
        }
      ];
    }).config;
in
assert nixos.features.nvidia.enable;
assert
  nixos.hardware.nvidia.package.drvPath == nixos.boot.kernelPackages.nvidiaPackages.beta.drvPath;
assert acceptsDarwinNvidia { };
assert acceptsDarwinNvidia { nvidia.enable = false; };
assert acceptsDarwinNvidia { nvidia.enable = lib.mkIf false true; };
assert !(acceptsDarwinNvidia { nvidia.enable = true; });
assert !(builtins.tryEval override.features).success;
assert !(builtins.tryEval overrideHost.host).success;
assert builtins.all (c: c.host.hostname == "test" && c.host.traits == host.traits) [
  home
  linux
  mac
];
assert !(features ? host || features ? traits || home ? traits);
assert features == linux.features && features == mac.features;
assert !(features ? home || features ? system || features ? nixos || features ? darwin);
assert host.traits.dev.nix.enable && !host.traits.dev.ops.enable;
# tools_home/system/ inherits home; child_nixos/ and extra_nixos.nix override it.
assert
  home.labels == [
    "first"
    "home"
    "inherited"
  ];
assert
  linux.labels == [
    "shared"
    "linux"
    "overridden"
  ];
assert
  mac.labels == [
    "shared"
    "mac"
    "nested"
  ];
true
