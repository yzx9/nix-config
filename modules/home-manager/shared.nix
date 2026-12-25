{
  config,
  inputs,
  lib,
  ...
}:

{
  imports = [
    inputs.self.homeManagerModules.default
    ../_shared/options.nix
  ];

  age.identityPaths = [ "${config.home.homeDirectory}/.config/agenix/identity.txt" ];

  # See: ryantm/agenix#352
  launchd.agents.activate-agenix.config.KeepAlive.Crashed = lib.mkForce true;
}
