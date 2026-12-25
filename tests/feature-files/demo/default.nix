{ config, lib, ... }:

{
  options.features.demo.enable = lib.mkEnableOption "demo" // {
    default = config.host.traits.dev.ai.enable;
  };
}
