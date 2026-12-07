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

  host = { pkgs, ... }: {
    imports = [ ./cage.nix ];

    # LAN1 = RTL8125 on PCI 0004:41:00.0. Use its existing predictable name
    # so switching the installed system does not depend on a boot-time rename.
    networking = (mkNetworkingLab "enP4p65s0" "10.6.141.236") // {
      useDHCP = false;
    };

    # RK3588S Mali-G610 command-stream firmware for the graphical session.
    hardware.firmware = [
      (pkgs.runCommand "r6s-mali-firmware" { passthru.compressFirmware = false; } ''
        dest="$out/lib/firmware/arm/mali"
        mkdir -p "$dest"
        cp -rL ${pkgs.linux-firmware}/lib/firmware/arm/mali/arch10.8 "$dest/"
      '')
    ];
  };
}
