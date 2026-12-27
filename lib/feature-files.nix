lib:

let
  scopes = [
    "home"
    "system"
    "nixos"
    "darwin"
  ];

  suffixScope = fallback: name: lib.findFirst (s: lib.hasSuffix "_${s}" name) fallback scopes;

  # Bare scope names are special only for files: home.nix, not home/.
  fileScope =
    fallback: name:
    let
      stem = lib.removeSuffix ".nix" name;
    in
    if builtins.elem stem scopes then stem else suffixScope fallback stem;
in
{
  inherit scopes;

  discover =
    root:
    let
      walk =
        scope: dir:
        lib.concatLists (
          lib.mapAttrsToList (
            name: type:
            let
              path = dir + "/${name}";
            in
            if lib.hasPrefix "." name || lib.hasPrefix "_" name then
              [ ]
            else if type == "directory" then
              walk (suffixScope scope name) path
            else if
              type == "regular" && lib.hasSuffix ".nix" name && !(dir == root && name == "default.nix")
            then
              [ { ${fileScope scope name} = path; } ]
            else
              [ ]
          ) (builtins.readDir dir)
        );
    in
    lib.genAttrs ([ "default" ] ++ scopes) (_: [ ]) // lib.zipAttrs (walk "default" root);
}
