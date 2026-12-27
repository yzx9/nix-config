{
  config,
  pkgs,
  lib,
  ...
}:

let
  skills = import ./_skills.nix { inherit pkgs; };
  isDarwin = pkgs.stdenvNoCC.hostPlatform.isDarwin;
  codex-notify = pkgs.replaceVars ./codex-notify.py {
    TERMINAL_NOTIFIER = if isDarwin then "${pkgs.terminal-notifier}/bin/terminal-notifier" else "";
    NOTIFY_SEND = if isDarwin then "" else "${lib.getBin pkgs.libnotify}/bin/notify-send";
  };

  codex' = pkgs.writeShellApplication {
    name = "codex";

    derivationArgs = {
      inherit (pkgs.codex) pname version;
    };

    runtimeInputs = [
      pkgs.yzx9.with-secrets
      pkgs.codex
    ]
    ++ lib.optional pkgs.stdenvNoCC.hostPlatform.isLinux pkgs.bubblewrap;

    runtimeEnv.HTTPS_PROXY = config.features.proxy.http;

    text = ''
      exec with-secrets "${config.age.secrets."llm-api-keys".path}" \
        -- codex "$@"
    '';
  };
in
{
  programs.codex = {
    enable = config.host.traits.dev.ai.enable;
    package = if config.host.traits.personal then codex' else pkgs.codex;
    inherit skills;

    mutableSettings = true;

    settings = {
      model = "gpt-6.3-astra";
      model_reasoning_effort = "high";

      sandbox_mode = "workspace-write";
      approval_policy = "on-request";
      approvals_reviewer = "auto_review";
      allow_login_shell = false;

      notify = [
        "${pkgs.python3}"
        "${codex-notify}"
      ];

      mcp_servers = { };
    };
  };
}
