{
  config,
  inputs,
  pkgs,
  ...
}:

{
  imports = [
    inputs.self.homeManagerModules.default
    inputs.agenix.homeManagerModules.default

    {
      home.packages = [
        config.nix.package
        pkgs.kitty.terminfo # always install kitty terminfo
      ];

      programs.zsh.completionInit = "autoload -U compinit && compinit -u";
    }
  ];
}
