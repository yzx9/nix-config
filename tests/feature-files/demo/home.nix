{ config, lib, ... }:

lib.mkIf config.features.demo.enable {
  labels = import ./labels.nix;
}
