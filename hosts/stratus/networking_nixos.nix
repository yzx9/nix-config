{ lib, ... }:

let
  inherit (import ../_shared.nix) mkNetworkingLab;
in
{
  networking = lib.mkMerge [
    (mkNetworkingLab {
      interface = "br0";
      address = "10.6.141.236";
    })

    {
      bridges.br0.interfaces = [
        "enP4p65s0" # 2.5G LAN1
        "enP3p49s0" # 2.5G WAN
      ];

      # LAN2, 1000M
      interfaces.end0 = {
        useDHCP = false;
        ipv4.addresses = [
          {
            address = "192.168.77.1";
            prefixLength = 24;
          }
        ];
      };
    }
  ];
}
