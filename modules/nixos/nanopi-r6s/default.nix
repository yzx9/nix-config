# Base system on both NanoPi R6S boards, including the already-flashed eMMC.
{
  config,
  pkgs,
  lib,
  ...
}:

{
  imports = [ ./user_button.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = false;
  # Use the Mainline DT supplied and fixed up by the board's EDK2.
  boot.initrd.availableKernelModules = [
    "mmc_block"
    "sdhci_of_dwcmshc" # RK3588S eMMC controller
    "dw_mmc_rockchip" # microSD controller
  ];
  boot.growPartition = true;
  fileSystems."/" = {
    device = "/dev/disk/by-label/R6S_ROOT";
    fsType = "ext4";
    autoResize = true;
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-label/ESP";
    fsType = "vfat";
    options = [ "umask=0077" ];
  };

  # The two 2.5 GbE ports use RTL8125 NICs. Retain upstream firmware compression.
  hardware.firmware = [
    (pkgs.runCommand "rtl8125-firmware" { passthru.compressFirmware = false; } ''
      dest="$out/lib/firmware/rtl_nic"
      mkdir -p "$dest"
      cp -L ${pkgs.linux-firmware}/lib/firmware/rtl_nic/rtl8125*.fw* "$dest/"
    '')
  ];

  services.openssh = {
    authorizedKeysInHomedir = false;
    settings = {
      AllowUsers = [ config.my.user.name ];
      AuthenticationMethods = "publickey";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  users = {
    mutableUsers = false;

    users = {
      root.hashedPassword = "!";

      ${config.my.user.name} = {
        initialPassword = lib.mkForce null;
        hashedPassword = "!";
        openssh.authorizedKeys.keyFiles = [ ../../../secrets/id-auth.pub ];
      };
    };
  };

  security.sudo.wheelNeedsPassword = false;
}
