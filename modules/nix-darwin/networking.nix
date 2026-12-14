{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.my.proxy;

  settingsFiles = [
    config.age.secrets."xray.json".path
    config.age.secrets."xray_darwin.json".path
  ];
in
lib.mkIf cfg.selfHost.enable {
  age.secrets = {
    "xray.json".file = ../../secrets/xray.json.age;
    "xray_darwin.json".file = ../../secrets/xray_darwin.json.age;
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
      ++ lib.concatMap (file: [
        "-config"
        file
      ]) settingsFiles
    );

    serviceConfig = {
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "/var/log/xray.log";
      StandardErrorPath = "/var/log/xray.log";
    };
  };
}
