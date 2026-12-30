{
  config,
  lib,
  modulesPath,
  ...
}:

let
  subvolume = name: {
    device = "/dev/disk/by-uuid/5f3743b7-0c00-40ba-a094-204baa513edc";
    fsType = "btrfs";
    options = [
      "subvol=@${name}"
      "compress=zstd:3"
      "noatime"
      "discard=async"
    ];
  };
in
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "nvme"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  fileSystems = {
    "/" = subvolume "root";
    "/home" = subvolume "home";
    "/nix" = subvolume "nix" // {
      neededForBoot = true;
    };
    "/boot" = {
      device = "/dev/disk/by-uuid/367C-2E55";
      fsType = "vfat";
      options = [
        "fmask=0077"
        "dmask=0077"
      ];
    };
  };

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
