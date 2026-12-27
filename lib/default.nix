{
  nixpkgs,
  nixos-raspberrypi,
  nix-darwin,
  agenix,
  home-manager,
  ...
}@inputs:

let
  specialArgs = { inherit inputs; };
  evalFeatures = import ./features.nix inputs;
  files = import ../features nixpkgs.lib;
  inherit (import ./feature-files.nix nixpkgs.lib) discover;

  # Keep native modules at their original import depth: routing them through
  # deferredModule would change the merge order of packages and activation scripts.
  platformModules = {
    nixos = [
      inputs.self.nixosModules.default
      agenix.nixosModules.default
      home-manager.nixosModules.home-manager
    ];
    darwin = [
      agenix.darwinModules.default
      home-manager.darwinModules.home-manager
    ];
  };

  mkModules =
    cfg:
    let
      local = if cfg ? dir then discover cfg.dir else { };
      parts = evalFeatures [
        { imports = files.default ++ (local.default or [ ]); }
        cfg.config
      ];
      inherit (parts) host;
      home = [
        (cfg.home or { })
        { imports = local.home or [ ]; }
        parts.home
        inputs.self.homeManagerModules.default
        agenix.homeManagerModules.default
      ];
    in
    {
      inherit home host;
      system =
        platform: boards:
        let
          native = [
            (cfg.host or { })
            { imports = (local.system or [ ]) ++ (local.${platform} or [ ]); }
          ];
        in
        (if boards == [ ] then native else [ { imports = boards ++ native; } ])
        ++ [
          parts.system
          parts.${platform}
          {
            imports = files.system ++ platformModules.${platform} ++ files.${platform};
            age.identityPaths = [ "/etc/agenix/identity.txt" ];
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              extraSpecialArgs = specialArgs;
              users.${host.user.name}.imports = files.home;
              sharedModules = home;
            };
          }
        ];
    };

  # Use the literal cfg.config.host.hostname for output keys so listing hosts
  # never forces another host's feature evaluation.
  mkNixosConfiguration =
    boards: cfg:
    let
      modules = mkModules cfg;
    in
    {
      nixosConfigurations."${cfg.config.host.hostname}" = nixpkgs.lib.nixosSystem {
        inherit (modules.host) system;
        inherit specialArgs;
        modules = modules.system "nixos" boards;
      };
    };
in
{
  mkNixosConfiguration = mkNixosConfiguration [ ];

  mkNixosNanopiR6sConfiguration =
    cfg:
    let
      host = mkNixosConfiguration [ ./nanopi-r6s ] cfg;
    in
    host
    // {
      images = nixpkgs.lib.mapAttrs (
        _: system: import ./nanopi-r6s/image.nix { inherit (system) config pkgs lib; }
      ) host.nixosConfigurations;
    };

  mkNixosRpiConfiguration =
    cfg:
    let
      modules = mkModules cfg;
      rpiCommonModules = modules.system "nixos" [ ] ++ [
        {
          # Rpi use custom bootloader
          boot.loader.raspberry-pi.bootloader = "kernel";
          boot.loader.systemd-boot.enable = false;
          boot.loader.efi.canTouchEfiVariables = false;

          nix.settings = {
            substituters = [
              "https://nixos-raspberrypi.cachix.org"
            ];

            trusted-public-keys = [
              "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
            ];
          };
        }
      ];

      rpiSpecialArgs = specialArgs // {
        inherit nixos-raspberrypi;
      };

      # Build the Raspberry Pi NixOS system from the shared module set.
      # `extraModules` is used to layer the `sd-image` module on top for image
      # builds without affecting the running system.
      rpiSystem =
        extraModules:
        nixos-raspberrypi.lib.nixosSystem {
          inherit (modules.host) system;
          modules = rpiCommonModules ++ extraModules;
          specialArgs = rpiSpecialArgs;
        };
    in
    {
      nixosConfigurations."${cfg.config.host.hostname}" = rpiSystem [ ];

      # Pre-provisioned SD-card image, built from the very same host config.
      # The `sd-image` module is added only here so the running system stays
      # untouched; it produces `config.system.build.sdImage` with the
      # `FIRMWARE` / `NIXOS_SD` partition labels already expected by the
      # host's `hardware-configuration_nixos.nix`.
      images."${cfg.config.host.hostname}" =
        (rpiSystem [ nixos-raspberrypi.nixosModules.sd-image ]).config.system.build.sdImage;
    };

  mkDarwinConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      darwinConfigurations."${cfg.config.host.hostname}" = nix-darwin.lib.darwinSystem {
        inherit (modules.host) system;
        inherit specialArgs;
        modules = modules.system "darwin" [ ];
      };
    };

  mkHomeConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      homeConfigurations."${cfg.config.host.hostname}" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.${modules.host.system};
        modules = modules.home ++ [
          { imports = [ ./home-manager.nix ] ++ files.home; }
        ];
        extraSpecialArgs = specialArgs;
      };
    };
}
