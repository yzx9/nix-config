inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLab;
in
inputs.self.lib.mkNixosRpiConfiguration {
  config.my = {
    hostname = "yzx9-rpi5";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;

    proxy.selfHost = {
      enable = true;
      public = true;
    };

    tailscale = {
      enable = true;
      useProxy = true;
    };
  };

  host = {
    imports = [
      ./atuin.nix
      ./backup.nix
      ./freshrss.nix
      ./frpc.nix
      ./glm-keepalive.nix
      ./hardware-configuration.nix
      ./mysql.nix
      ./radicale.nix
      ./readeck.nix
      ./trilium.nix
      ./vikunja.nix
    ];

    networking = mkNetworkingLab "end0" "10.6.141.234";
  };
}
