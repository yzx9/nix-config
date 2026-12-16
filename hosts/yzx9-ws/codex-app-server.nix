{ config, lib, ... }:

lib.mkIf config.programs.codex.enable {
  # Desktop's SSH bootstrap runs in a non-interactive shell. Keep the proxy,
  # but leave the default socket to systemd (openai/codex#24542).
  programs.zsh.envExtra = ''
    if [[ -n "$SSH_CONNECTION" ]]; then
      export CODEX_SSH_SKIP_APP_SERVER_BOOT=true
    fi
  '';

  systemd.user.services.codex-app-server = {
    Unit = {
      Description = "Codex App Server";
      # The Codex wrapper needs the runtime llm-api-keys file.
      Wants = [ "agenix.service" ];
      After = [ "agenix.service" ];
    };

    Service = {
      Type = "exec";
      # Use the default control socket for both SSH proxy and remote-control pair.
      # systemd owns the foreground process, not `codex app-server daemon`.
      ExecStart = "${lib.getExe config.programs.codex.package} app-server --listen unix:// --remote-control";
      WorkingDirectory = "%h";
      Restart = "on-failure";
      RestartSec = 5;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
