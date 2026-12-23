{ pkgs, ... }:

{
  # https://nixos.wiki/wiki/Using_X_without_a_Display_Manager
  services.xserver = {
    enable = true;
    autorun = false;
    displayManager.startx.enable = true;
    desktopManager.xfce.enable = true;
  };

  environment.etc."X11/xinit/xinitrc".source = "${pkgs.xfce4-session}/bin/startxfce4";
}
