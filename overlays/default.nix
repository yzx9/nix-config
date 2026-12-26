{ nixpkgs, ... }@inputs:

let
  inherit (nixpkgs) lib;

  overlays = {
    nur = import ./nur.nix inputs;
    packages = import ./packages.nix inputs;

    aerospace = import ./aerospace.nix;
    super-productivity = import ./super-productivity.nix;
    terminal-notifier = import ./terminal-notifier.nix;
  };
in
overlays
// {
  default = lib.composeManyExtensions (lib.attrValues overlays);
}
