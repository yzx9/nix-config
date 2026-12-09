inputs:

let
  inherit (import ../_shared.nix) user_yzx9 mkNetworkingLab;
in
inputs.self.lib.mkNixosNanopiR6sConfiguration {
  config.my = {
    hostname = "yzx9-r6s";
    type = "nixos";
    system = "aarch64-linux";
    user = user_yzx9;

    proxy.httpPublic = "http://10.6.141.234:12345";
    tailscale = {
      enable = true;
      useProxy = true;
    };
  };

  host = {
    imports = [ ./cage.nix ];

    networking = (mkNetworkingLab "br0" "10.6.141.236") // {
      bridges.br0.interfaces = [
        "enP4p65s0" # 2.5G LAN
        "enP3p49s0" # 2.5G WAN
      ];
    };
  };
}
