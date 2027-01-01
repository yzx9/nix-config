{ nixpkgs, ... }@inputs:

let
  inherit (nixpkgs) lib;

  overlays = {
    nur = import ./nur.nix inputs;
    packages = import ./packages.nix inputs;

    aerospace = import ./aerospace.nix;
    # Use the binary until Envoy picks up the libc++ 23 fix in DataDog/dd-trace-cpp#395.
    envoy = _: prev: {
      envoy = prev.envoy-bin;
    };
    super-productivity = import ./super-productivity.nix;
    terminal-notifier = import ./terminal-notifier.nix;
  };
in
overlays
// {
  default = lib.composeManyExtensions (lib.attrValues overlays);
}
