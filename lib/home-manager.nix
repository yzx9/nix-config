# Standalone Home Manager cannot rely on system-wide packages or shell setup.
{ config, pkgs, ... }:

{
  home.packages = [
    config.nix.package
    pkgs.kitty.terminfo # always install kitty terminfo
  ];

  programs.zsh.completionInit = "autoload -U compinit && compinit -u";
}
