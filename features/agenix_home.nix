{ config, lib, ... }:

{
  age.identityPaths = [ "${config.home.homeDirectory}/.config/agenix/identity.txt" ];

  # See: ryantm/agenix#352
  launchd.agents.activate-agenix.config.KeepAlive.Crashed = lib.mkForce true;
}
