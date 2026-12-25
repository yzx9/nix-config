{ config, lib, ... }:

{
  options.features.demo.enable = lib.mkEnableOption "demo" // {
    default = config.features.traits.dev.ai.enable;
  };
}
