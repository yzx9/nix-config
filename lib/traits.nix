{ config, lib, ... }:

let
  inherit (config.host) traits;

  checkTrust.assertions = lib.optional traits.trusted {
    assertion = traits.personal;
    message = "host.traits.trusted requires host.traits.personal to be true.";
  };
in
{
  options.host.traits = {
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

  config.home = checkTrust;
  config.system = checkTrust;
}
