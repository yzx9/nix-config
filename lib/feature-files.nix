lib:

let
  scopes = [
    "home"
    "system"
    "nixos"
    "darwin"
  ];
  entries = [ "default" ] ++ scopes;

  # A directory can contribute both a feature module and native modules.
  # Leave all other files and subdirectories to the feature itself.
  directoryModules =
    dir:
    let
      files = builtins.readDir dir;
      present = scope: files."${scope}.nix" or null == "regular";
    in
    lib.genAttrs (builtins.filter present entries) (scope: dir + "/${scope}.nix");

  # foo_home.nix is shorthand for foo/home.nix; foo.nix is an outer module.
  fileScope = name: lib.findFirst (s: lib.hasSuffix "_${s}.nix" name) "default" scopes;
in
{
  inherit scopes;

  discover =
    dir:
    let
      modules = lib.mapAttrsToList (
        name: type:
        let
          path = dir + "/${name}";
        in
        if name == "default.nix" || lib.hasPrefix "." name || lib.hasPrefix "_" name then
          { }
        else if type == "directory" then
          directoryModules path
        else if type == "regular" && lib.hasSuffix ".nix" name then
          { ${fileScope name} = path; }
        else
          { }
      ) (builtins.readDir dir);
    in
    lib.genAttrs entries (_: [ ]) // lib.zipAttrs modules;
}
