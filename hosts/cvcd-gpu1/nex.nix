{ config, ... }:

{
  imports = [
    (import ../_nex.nix {
      host = "cvcd-gpu1";
      count = 2;
      workDirBase = "/data/nex";
      tokenFile = "${config.xdg.stateHome}/github-runners/nex-registration-token";
      tokenType = "registration";
    })
  ];
}
