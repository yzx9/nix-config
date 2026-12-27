{ config, pkgs, ... }:

{
  services.cage = {
    enable = true;
    user = config.host.user.name;
    extraArguments = [ "-s" ];

    program = pkgs.writeShellScript "firefox-kiosk" ''
      export MOZ_ENABLE_WAYLAND=1
      export GDK_BACKEND=wayland

      exec ${pkgs.firefox}/bin/firefox \
        --kiosk \
        "http://10.6.141.233:15932"
    '';
  };

  fonts.packages = with pkgs; [
    noto-fonts-cjk-sans
  ];
}
