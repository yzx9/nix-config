{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.xray;
  inherit (lib) types;
  sourceOf =
    fragment:
    if types.path.check fragment then
      "${fragment}"
    else
      pkgs.writeText "xray.json" (builtins.toJSON fragment);

  # Upstream loads the first file as config.json. Only the remaining files
  # need extra credentials; keep their basenames for Xray's merge rules.
  extraCredentials = lib.imap1 (i: source: {
    inherit source;
    id = "${toString i}-${lib.strings.sanitizeDerivationName (baseNameOf (toString source))}";
  }) (builtins.tail cfg.settingsFiles);
in
{
  options.services.xray.settingsFiles = lib.mkOption {
    type = types.listOf (types.either types.path (types.attrsOf types.json));
    default = [ ];
    apply = map sourceOf;
    example = lib.literalExpression ''
      [
        { log.loglevel = "warning"; }
        "/run/xray.json"
        { routing.domainStrategy = "AsIs"; }
      ]
    '';
    description = ''
      JSON objects and absolute JSON file paths, passed to Xray in list order.
      Across modules, use `lib.mkBefore` or `lib.mkAfter` to control ordering.
      Inline objects are stored in the Nix store; use runtime path strings for secrets.
      Use this instead of `settings` or `settingsFile`.
    '';
  };

  config = lib.mkIf (cfg.enable && cfg.settingsFiles != [ ]) {
    services.xray.settingsFile = builtins.head cfg.settingsFiles;

    systemd.services.xray.serviceConfig = lib.mkIf (extraCredentials != [ ]) {
      LoadCredential = lib.mkAfter (map (c: "${c.id}:${c.source}") extraCredentials);
      ExecStart = lib.mkForce (
        "${lib.getExe cfg.package} run -format json -config %d/config.json "
        + lib.concatMapStringsSep " " (c: "-config %d/${c.id}") extraCredentials
      );
    };
  };
}
