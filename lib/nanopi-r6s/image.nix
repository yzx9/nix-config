{
  pkgs,
  config,
  lib,
}:
let
  # Let nixpkgs install this host's generation, Nix database and systemd-boot.
  # Its first partition starts at 8 MiB, so this donor is NOT flashable on R6S.
  donor = import (pkgs.path + "/nixos/lib/make-disk-image.nix") {
    inherit pkgs config lib;
    name = "${config.networking.hostName}-donor";
    format = "raw";
    partitionTableType = "efi";
    diskSize = "auto";
    bootSize = "1G";
    fsType = "ext4";
    label = "R6S_ROOT";
    copyChannel = false;
  };

  firmware = pkgs.fetchurl {
    url = "https://github.com/edk2-porting/edk2-rk3588/releases/download/v1.1/nanopi-r6s_UEFI_Release_v1.1.img";
    hash = "sha256-VXM7NRQBW8hvYA+pBOgE3TjBTVONGnq1KZagpYUjhSU=";
  };
in
pkgs.runCommand "${config.networking.hostName}-emmc-image"
  {
    nativeBuildInputs = with pkgs; [
      e2fsprogs
      gptfdisk
      mtools
      util-linux
      zstd
    ];
  }
  ''
    bash ${./assemble-image.sh} ${donor}/nixos.img ${firmware} ${config.system.build.toplevel} ${config.networking.hostName}.img
    mkdir -p "$out/sd-image"
    zstd -T"$NIX_BUILD_CORES" ${config.networking.hostName}.img -o "$out/sd-image/${config.networking.hostName}.img.zst"
    cd "$out/sd-image"
    sha256sum ${config.networking.hostName}.img.zst > SHA256SUMS
  ''
