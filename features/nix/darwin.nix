{
  # Avoid macOS Application Firewall scanning /nix/store/.links.
  # https://github.com/NixOS/nix/issues/14629
  # https://github.com/NixOS/nix/issues/15590
  nix.settings.auto-optimise-store = false;
  nix.optimise.automatic = false;

  ## Enable sandboxing for Nix builds
  # nix.settings.sandbox = true;
}
