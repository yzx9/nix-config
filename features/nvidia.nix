{ config, lib, ... }:

let
  cfg = config.features.nvidia;
in
{
  options.features.nvidia = {
    enable = lib.mkEnableOption "NVIDIA driver";

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Driver package, defaulting to the stable driver for the NixOS kernel.";
    };
  };

  config = lib.mkIf cfg.enable {
    features.nixpkgs.allowUnfreePackages = [
      "nvidia-x11"
      "nvidia-settings"
      "nvidia-persistenced"
    ];

    nixos =
      { config, pkgs, ... }:
      {
        nixpkgs.config = {
          cudaSupport = true;
          allowUnfreePredicate = pkgs._cuda.lib.allowUnfreeCudaPredicate;
        };

        # Using the nixos-cuda cache
        nix.settings = {
          substituters = [
            # "https://cache.flox.dev"
            "https://cache.nixos-cuda.org"
          ];

          trusted-public-keys = [
            # "flox-cache-public-1:7F4OyH7ZCnFhcze3fJdfyXYLQw/aV7GEed86nQ7IsOs="
            "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
          ];

          system-features = [ "cuda" ];
        };

        # Enable graphics
        hardware.graphics.enable = true;

        # Load nvidia driver for Xorg and Wayland
        services.xserver.videoDrivers = [ "nvidia" ];

        hardware.nvidia = {
          # Modesetting is required.
          modesetting.enable = true;

          # Nvidia power management. Experimental, and can cause sleep/suspend to fail.
          # Enable this if you have graphical corruption issues or application crashes after waking
          # up from sleep. This fixes it by saving the entire VRAM memory to /tmp/ instead
          # of just the bare essentials.
          powerManagement.enable = false;

          # Fine-grained power management. Turns off GPU when not in use.
          # Experimental and only works on modern Nvidia GPUs (Turing or newer).
          powerManagement.finegrained = false;

          # Use the NVidia open source kernel module (not to be confused with the
          # independent third-party "nouveau" open source driver).
          # Support is limited to the Turing and later architectures. Full list of
          # supported GPUs is at:
          # https://github.com/NVIDIA/open-gpu-kernel-modules#compatible-gpus
          # Only available from driver 515.43.04+
          # Currently alpha-quality/buggy, so false is currently the recommended setting.
          open = true;

          # Enable the Nvidia settings menu,
          # accessible via `nvidia-settings`.
          nvidiaSettings = true;

          # Optionally, you may need to select the appropriate driver version for your specific GPU.
          package =
            if cfg.package != null then cfg.package else config.boot.kernelPackages.nvidiaPackages.stable;
        };

        # environment.systemPackages = [ pkgs.cudaPackages.cudatoolkit ];
      };

    darwin = throw "features.nvidia is only supported on NixOS, not Darwin.";
  };
}
