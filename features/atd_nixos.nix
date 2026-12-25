{ config, ... }:

{
  services.atd.enable = config.host.traits.daily;
}
