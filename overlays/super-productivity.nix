final: prev:

let
  version = "20.4.0";
in
{
  # Backport of NixOS/nixpkgs#591637. Drop once our nixpkgs pin includes it.
  super-productivity =
    if prev.lib.versionOlder prev.super-productivity.version version then
      prev.super-productivity.overrideAttrs (
        finalAttrs: old: {
          inherit version;

          src = final.fetchFromGitHub {
            owner = "super-productivity";
            repo = "super-productivity";
            tag = "v${finalAttrs.version}";
            hash = "sha256-ogBzAPG5QmI6FJO9DkyHMulhEIGVhFYAGqcr+p2KQf0=";
          };

          npmDeps = old.npmDeps.overrideAttrs (_: {
            outputHash = "sha256-2NVYDQemSy9TZ7Tz9a8IzD3CY8+OobILOYuP/pYF+l0=";
          });

          meta = old.meta // {
            maintainers = old.meta.maintainers ++ [ final.lib.maintainers.yzx9 ];
          };
        }
      )
    else
      prev.super-productivity;
}
