{ config, lib, ... }:

let
  cfg = config.features.proxy;
in
{
  options.features.proxy = {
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
      default = if cfg.selfHost.enable then cfg.selfHost.socks5Port else null;
    };

    httpPort = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = if cfg.selfHost.enable then cfg.selfHost.httpPort else null;
    };

    httpPublicPort = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = if cfg.selfHost.enable then cfg.selfHost.httpPublicPort else null;
    };

    socks5 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if cfg.selfHost.enable then "socks5://127.0.0.1:${toString cfg.selfHost.socks5Port}" else null;
    };

    http = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if cfg.selfHost.enable then "http://127.0.0.1:${toString cfg.selfHost.httpPort}" else null;
    };

    httpPublic = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if cfg.selfHost.enable then "http://127.0.0.1:${toString cfg.selfHost.httpPublicPort}" else null;
    };
  };

  config = {
    nixos =
      { config, ... }:
      lib.mkMerge [
        (lib.mkIf (cfg.httpPublic != null) {
          # Configure network proxy if necessary
          networking.proxy.default = cfg.httpPublic;
          networking.proxy.noProxy = "10.1.0.0/16,10.152.183.0/24,127.0.0.1,localhost,internal.domain";
        })

        (lib.mkIf cfg.selfHost.enable {
          age.secrets = {
            "xray.json".file = ../secrets/xray.json.age;
            "xray_linux.json".file = ../secrets/xray_linux.json.age;
          };

          services.xray = {
            enable = true;
            settingsFiles = [
              config.age.secrets."xray.json".path
              config.age.secrets."xray_linux.json".path
            ];
          };

          networking.firewall.allowedTCPPorts = lib.optionals cfg.selfHost.public [
            cfg.selfHost.httpPublicPort
          ];

          systemd.services.xray.restartTriggers = [
            "${config.age.secrets."xray.json".file}"
            "${config.age.secrets."xray_linux.json".file}"
          ];
        })
      ];

    darwin =
      { config, pkgs, ... }:

      lib.mkIf cfg.selfHost.enable {
        age.secrets = {
          "xray.json".file = ../secrets/xray.json.age;
          "xray_darwin.json".file = ../secrets/xray_darwin.json.age;
        };

        # To restart service: `launchctl kickstart -k system/org.nixos.xray`
        launchd.daemons.xray = {
          path = [ pkgs.xray ];

          # Use command to retain nix-darwin's wait4path wrapper.
          command = lib.escapeShellArgs (
            [
              (lib.getExe pkgs.xray)
              "run"
              "-format"
              "json"
            ]
            ++
              lib.concatMap
                (file: [
                  "-config"
                  file
                ])
                [
                  config.age.secrets."xray.json".path
                  config.age.secrets."xray_darwin.json".path
                ]
          );

          serviceConfig = {
            RunAtLoad = true;
            KeepAlive = true;
            StandardOutPath = "/var/log/xray.log";
            StandardErrorPath = "/var/log/xray.log";
          };
        };
      };
  };
}
