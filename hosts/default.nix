{ nixpkgs, ... }@inputs:

let
  inherit (nixpkgs) lib;
  # Register only direct children. Each host discovers its own modules lazily.
  hosts = lib.filterAttrs (
    name: type:
    type == "directory"
    && !lib.hasPrefix "." name
    && !lib.hasPrefix "_" name
    && (builtins.readDir (./. + "/${name}"))."default.nix" or null == "regular"
  ) (builtins.readDir ./.);
  outputs = lib.mapAttrsToList (name: _: import (./. + "/${name}") inputs) hosts;
in
lib.foldr lib.recursiveUpdate { } outputs
