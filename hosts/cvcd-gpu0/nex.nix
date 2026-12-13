{ config, ... }:

{
  imports = [
    (import ../_nex.nix {
      host = "cvcd-gpu0";
      count = 2;
      workDirBase = "/fs/shared/nex";
      tokenFile = "${config.xdg.stateHome}/github-runners/nex-registration-token";
      tokenType = "registration";
    })
  ];
}
