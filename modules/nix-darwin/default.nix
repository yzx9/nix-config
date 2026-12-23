{ inputs, ... }:

{
  imports = [
    inputs.agenix.darwinModules.default
    inputs.home-manager.darwinModules.home-manager

    ../_shared/apps.nix
    ../_shared/nix.nix
    ../_shared/nix-system.nix
    ../_shared/options.nix

    ./aerospace.nix
    ./docker.nix
    ./homebrew.nix
    ./networking.nix
    ./nix.nix
    ./ssh.nix
    ./system.nix
    ./tailscale.nix
  ];
}
