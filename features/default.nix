# foo.nix and foo/default.nix are feature modules. For native modules use
# foo_home.nix or foo/home.nix (also system, nixos, darwin). All can coexist.
lib: (import ../lib/feature-files.nix lib).discover ./.
