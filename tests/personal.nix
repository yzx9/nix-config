# Test the trust constraint independently of any deployed host.
nixpkgs:
let
  valid =
    personal: trusted:
    let
      parts = import ../lib/features.nix { inherit nixpkgs; } [
        { features.traits = { inherit personal trusted; }; }
      ];
      check =
        module:
        let
          result = nixpkgs.lib.evalModules {
            modules = [
              (nixpkgs.outPath + "/nixos/modules/misc/assertions.nix")
              module
            ];
          };
        in
        builtins.all (a: a.assertion) result.config.assertions;
      systemValid = check parts.system;
    in
    assert systemValid == check parts.home;
    systemValid;
in
assert valid false false;
assert !(valid false true);
assert valid true false;
assert valid true true;
true
