{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.features.traits.dev.ai;
in
{
  imports = [
    ./chatgpt.nix
    ./claude-code
    ./claude-code-proxy.nix
    ./codex.nix
  ];

  # Secrets
  age.secrets = lib.mkIf (cfg.enable && config.features.traits.personal) {
    "llm-api-keys".file = ../../secrets/llm-api-keys.age;
  };

  programs.gstack.enable = cfg.enable;

  home.packages = lib.optionals cfg.enable (
    with pkgs;
    [
      skills
    ]
  );
}
