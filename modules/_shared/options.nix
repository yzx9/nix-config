{ config, lib, ... }:

let
  mkEnabledOption = name: (lib.mkEnableOption name) // { default = true; };
in
{
  options.my = {
    type = lib.mkOption {
      type = lib.types.enum [
        "nixos"
        "nix-darwin"
        "home-manager"
      ];
      description = "The type of configuration to generate";
    };

    hostname = lib.mkOption {
      type = lib.types.str;
      description = "The hostname of the machine";
    };

    system = lib.mkOption {
      type = lib.types.enum [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      description = "The system of the machine";
    };

    user = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "The name of the user";
      };

      git = {
        name = lib.mkOption {
          type = lib.types.str;
          description = "The name of the user";
        };

        email = lib.mkOption {
          type = lib.types.str;
          description = "The email of the user";
        };
      };
    };

    host = {
      personal = mkEnabledOption "personal identities, private host mappings and account data";

      trusted = lib.mkEnableOption "trusted host, allowing secrets to be installed";

      daily = lib.mkEnableOption "for daily use, including coding, will install many applications";

      gui = lib.mkEnableOption "for GUI use, will install GUI-specific applications";

      dev = {
        enable = lib.mkEnableOption "for development, will install development-specific applications";

        nix.enable = (lib.mkEnableOption "for Nix development, will install Nix-specific applications") // {
          default = config.my.host.dev.enable;
        };

        ops.enable = (lib.mkEnableOption "for Ops, will install Ops-specific applications") // {
          default = config.my.host.dev.enable;
        };

        # AI coding tools (claude-code, codex, opencode, claude-code-proxy)
        # stay on personal daily machines only — `daily` is what separates
        # them from shared dev boxes like cvcd-gpu*.
        ai.enable = (lib.mkEnableOption "AI coding tools (daily personal machines only)") // {
          default = config.my.host.daily && config.my.host.dev.enable;
        };
      };
    };

    allowUnfreePredicate = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of unfree package names to allow";
    };

    permittedInsecurePackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of insecure package names to permit";
    };

    proxy = {
      selfHost = {
        enable = lib.mkEnableOption "self-hosted proxy";
        public = lib.mkEnableOption "public & auto switching http proxy";

        socks5Port = lib.mkOption {
          type = lib.types.int;
          default = 10086;
        };

        httpPort = lib.mkOption {
          type = lib.types.int;
          default = 10087;
        };

        httpPublicPort = lib.mkOption {
          type = lib.types.int;
          default = 12345;
        };
      };

      socks5Port = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = if config.my.proxy.selfHost.enable then config.my.proxy.selfHost.socks5Port else null;
      };

      httpPort = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = if config.my.proxy.selfHost.enable then config.my.proxy.selfHost.httpPort else null;
      };

      httpPublicPort = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = if config.my.proxy.selfHost.enable then config.my.proxy.selfHost.httpPublicPort else null;
      };

      socks5 = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if config.my.proxy.selfHost.enable then
            "socks5://127.0.0.1:${toString config.my.proxy.selfHost.socks5Port}"
          else
            null;
      };

      http = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if config.my.proxy.selfHost.enable then
            "http://127.0.0.1:${toString config.my.proxy.selfHost.httpPort}"
          else
            null;
      };

      httpPublic = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if config.my.proxy.selfHost.enable then
            "http://127.0.0.1:${toString config.my.proxy.selfHost.httpPublicPort}"
          else
            null;
      };
    };

    tailscale = {
      enable = lib.mkEnableOption "Tailscale networking";
      useProxy = lib.mkEnableOption "using my.proxy.http for the Tailscale daemon";
    };

    nvidia = {
      enable = lib.mkEnableOption "NVIDIA driver";
      package = lib.mkOption {
        description = "The NVIDIA driver package to use";
        type = lib.types.package;
        default = config.boot.kernelPackages.nvidiaPackages.stable;
      };
    };

    docker = {
      enable = lib.mkEnableOption "docker";
      rootless = mkEnabledOption "rootless";
    };
  };

  config.assertions =
    lib.optional config.my.host.trusted {
      assertion = config.my.host.personal;
      message = "my.host.trusted requires my.host.personal to be true.";
    }
    ++ lib.optional (config.my.tailscale.enable && config.my.tailscale.useProxy) {
      assertion = config.my.proxy.http != null || config.my.proxy.httpPublic != null;
      message = "my.tailscale.useProxy requires my.proxy.{http, httpPublic} to be set.";
    };
}
