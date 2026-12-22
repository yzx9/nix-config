# Test the trust constraint independently of any deployed host.
nixpkgs:
let
  valid =
    personal: trusted:
    let
      result = nixpkgs.lib.evalModules {
        modules = [
          (nixpkgs.outPath + "/nixos/modules/misc/assertions.nix")
          ../modules/_shared/options.nix
          { my.host = { inherit personal trusted; }; }
        ];
      };
    in
    builtins.all (a: a.assertion) result.config.assertions;
in
assert valid false false;
assert !(valid false true);
assert valid true false;
assert valid true true;
true
