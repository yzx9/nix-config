# Github cli tool
{ config, ... }:

{
  programs.gh = {
    enable = config.host.traits.daily;

    gitCredentialHelper.enable = true;

    settings = {
      git_protocol = "ssh";

      aliases = {
        co = "pr checkout";
        pv = "pr view";
      };
    };
  };
}
