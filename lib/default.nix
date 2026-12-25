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

  mkModules =
    cfg:
    let
      # Feature definitions belong to the outer evaluation, not the native modules.
      nativeConfig = removeAttrs cfg.config [ "features" ];
      parts = evalFeatures [
        ../features
        { features = cfg.config.features or { }; }
      ];
      home = [
        nativeConfig
        (cfg.home or { })
        parts.home
      ];
    in
    {
      inherit home;
      system = platform: [
        nativeConfig
        (cfg.host or { })
        parts.system
        parts.${platform}
        {
          age.identityPaths = [ "/etc/agenix/identity.txt" ];
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            extraSpecialArgs = specialArgs;
            users.${cfg.config.my.user.name} = import ../home;
            sharedModules = home ++ [
              inputs.self.homeManagerModules.default
              agenix.homeManagerModules.default
            ];
          };
        }
      ];
    };

  mkNixosConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      nixosConfigurations."${cfg.config.my.hostname}" = nixpkgs.lib.nixosSystem {
        inherit (cfg.config.my) system;
        inherit specialArgs;
        modules = modules.system "nixos" ++ [ ../modules/nixos ];
      };
    };
in
{
  inherit mkNixosConfiguration;

  mkNixosNanopiR6sConfiguration =
    cfg:
    let
      inherit (cfg.config.my) hostname;
      host = mkNixosConfiguration (
        cfg
        // {
          host.imports = [
            ../modules/nixos/nanopi-r6s
            (cfg.host or { })
          ];
        }
      );
      inherit (host.nixosConfigurations.${hostname}) config pkgs lib;
    in
    host
    // {
      images.${hostname} = import ../modules/nixos/nanopi-r6s/image.nix { inherit config pkgs lib; };
    };

  mkNixosRpiConfiguration =
    cfg:
    let
      modules = mkModules cfg;
      rpiCommonModules = modules.system "nixos" ++ [
        ../modules/nixos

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
          inherit (cfg.config.my) system;
          modules = rpiCommonModules ++ extraModules;
          specialArgs = rpiSpecialArgs;
        };
    in
    {
      nixosConfigurations."${cfg.config.my.hostname}" = rpiSystem [ ];

      # Pre-provisioned SD-card image, built from the very same host config.
      # The `sd-image` module is added only here so the running system stays
      # untouched; it produces `config.system.build.sdImage` with the
      # `FIRMWARE` / `NIXOS_SD` partition labels already expected by the
      # host's `hardware-configuration.nix`.
      images."${cfg.config.my.hostname}" =
        (rpiSystem [ nixos-raspberrypi.nixosModules.sd-image ]).config.system.build.sdImage;
    };

  mkDarwinConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      darwinConfigurations."${cfg.config.my.hostname}" = nix-darwin.lib.darwinSystem {
        inherit (cfg.config.my) system;
        inherit specialArgs;
        modules = modules.system "darwin" ++ [ ../modules/nix-darwin ];
      };
    };

  mkHomeConfiguration =
    cfg:
    let
      modules = mkModules cfg;
    in
    {
      homeConfigurations."${cfg.config.my.hostname}" = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.${cfg.config.my.system};
        modules = modules.home ++ [ ../modules/home-manager ];
        extraSpecialArgs = specialArgs;
      };
    };
}
