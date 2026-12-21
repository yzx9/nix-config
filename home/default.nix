{
  config,
  inputs,
  lib,
  ...
}:

{
  imports = [
    inputs.self.homeManagerModules.default

    ../modules/_shared/options.nix

    ./ai

    ./apps.nix
    ./atuin.nix
    ./base.nix
    ./bat.nix
    ./btop.nix
    ./delta.nix
    ./firefox.nix
    ./fonts.nix
    ./fzf.nix
    ./gh.nix
    ./git.nix
    ./google-chrome.nix
    ./gopass.nix
    ./gpg.nix
    ./gradle.nix
    ./gtk.nix
    ./kitty.nix
    ./lazygit.nix
    ./nvim.nix
    ./sccache.nix
    ./shell.nix
    ./ssh.nix
    ./worktrunk.nix
    ./yazi.nix
  ];

  age.identityPaths = [
    "${config.home.homeDirectory}/.config/agenix/identity.txt"
    # Keep the old identities until the existing ciphertexts are rotated.
    "${config.home.homeDirectory}/.ssh/id_ed25519"
    "${config.home.homeDirectory}/.ssh/id_rsa"
  ];

  # See: ryantm/agenix#352
  launchd.agents.activate-agenix.config.KeepAlive.Crashed = lib.mkForce true;
}
