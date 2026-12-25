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

  # Keep native modules at their original import depth: routing them through
  # deferredModule would change the merge order of packages and activation scripts.
  userHome.imports = [ ../modules/home-manager/shared.nix ] ++ files.home;
  platforms = {
    nixos = ../modules/nixos;
    darwin = ../modules/nix-darwin;
  };

  mkModules =
    cfg:
    let
      parts = evalFeatures [
        { imports = files.default; }
        cfg.config
      ];
      inherit (parts) host;
      home = [
        (cfg.home or { })
        parts.home
      ];
    in
    {
      inherit home host;
      system = platform: [
        (cfg.host or { })
        parts.system
        parts.${platform}
        {
          age.identityPaths = [ "/etc/agenix/identity.txt" ];
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            extraSpecialArgs = specialArgs;
            users.${host.user.name} = userHome;
            sharedModules = home ++ [
              inputs.self.homeManagerModules.default
              agenix.homeManagerModules.default
            ];
          };
        }
        { imports = files.system; }
        platforms.${platform}
        { imports = files.${platform}; }
      ];
    };

  mkNixosConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      nixosConfigurations."${modules.host.hostname}" = nixpkgs.lib.nixosSystem {
        inherit (modules.host) system;
        inherit specialArgs;
        modules = modules.system "nixos";
      };
    };
in
{
  inherit mkNixosConfiguration;

  mkNixosNanopiR6sConfiguration =
    cfg:
    let
      host = mkNixosConfiguration (
        cfg
        // {
          host.imports = [
            ../modules/nixos/nanopi-r6s
            (cfg.host or { })
          ];
        }
      );
    in
    host
    // {
      images = nixpkgs.lib.mapAttrs (
        _: system: import ../modules/nixos/nanopi-r6s/image.nix { inherit (system) config pkgs lib; }
      ) host.nixosConfigurations;
    };

  mkNixosRpiConfiguration =
    cfg:
    let
      modules = mkModules cfg;
      rpiCommonModules = modules.system "nixos" ++ [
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
      nixosConfigurations."${modules.host.hostname}" = rpiSystem [ ];

      # Pre-provisioned SD-card image, built from the very same host config.
      # The `sd-image` module is added only here so the running system stays
      # untouched; it produces `config.system.build.sdImage` with the
      # `FIRMWARE` / `NIXOS_SD` partition labels already expected by the
      # host's `hardware-configuration.nix`.
      images."${modules.host.hostname}" =
        (rpiSystem [ nixos-raspberrypi.nixosModules.sd-image ]).config.system.build.sdImage;
    };

  mkDarwinConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      darwinConfigurations."${modules.host.hostname}" = nix-darwin.lib.darwinSystem {
        inherit (modules.host) system;
        inherit specialArgs;
        modules = modules.system "darwin";
      };
    };

  mkHomeConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      homeConfigurations."${modules.host.hostname}" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.${modules.host.system};
        modules = modules.home ++ [
          ../modules/home-manager
          userHome
        ];
        extraSpecialArgs = specialArgs;
      };
    };
}
