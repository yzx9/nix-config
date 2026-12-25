{ config, lib, ... }:

let
  inherit (config.features) traits;

  # Existing system and Home Manager modules read the same resolved traits.
  legacy = { config, lib, ... }: {
    options.my.host = lib.mkOption {
      type = lib.types.raw;
      readOnly = true;
      description = "Host traits from the feature configuration";
    };

    config.my.host = config.features.traits;
    config.assertions = lib.optional config.features.traits.trusted {
      assertion = config.features.traits.personal;
      message = "traits.trusted requires traits.personal to be true.";
    };
  };
in
{
  options.features.traits = {
    personal = lib.mkEnableOption "personal identities, private host mappings and account data" // {
      default = true;
    };

    trusted = lib.mkEnableOption "trusted host, allowing secrets to be installed";
    daily = lib.mkEnableOption "daily use";
    gui = lib.mkEnableOption "graphical applications";

    dev = {
      enable = lib.mkEnableOption "development tools";

      nix.enable = lib.mkEnableOption "Nix development tools" // {
        default = traits.dev.enable;
      };

      ops.enable = lib.mkEnableOption "Ops development tools" // {
        default = traits.dev.enable;
      };

      # Shared dev boxes are not daily machines.
      ai.enable = lib.mkEnableOption "AI coding tools" // {
        default = traits.daily && traits.dev.enable;
      };
    };
  };

  config.home = legacy;
  config.system = legacy;
}
