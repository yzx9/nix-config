{ config, lib, ... }:

let
  # After authorizing this computer in Desktop, store only CODEX_ENVIRONMENT_ID=<id>
  # here (mode 0600). Authentication uses the existing Codex ChatGPT login.
  envFile = "${config.xdg.configHome}/codex/exec-server.env";
in
{
  systemd.user.services.codex-exec-server = {
    Unit = {
      Description = "Codex Exec Server for ChatGPT Dot";
      ConditionPathExists = envFile;
      # The same Codex wrapper as the app server needs the runtime llm-api-keys file.
      Wants = [ "agenix.service" ];
      After = [ "agenix.service" ];
    };

    Service = {
      Type = "exec";
      WorkingDirectory = "%h";
      EnvironmentFile = envFile;
      UnsetEnvironment = "DISPLAY WAYLAND_DISPLAY CODEX_EXEC_SERVER_EXIT_ON_STDIN_CLOSE";
      ExecStart =
        "${lib.getExe config.programs.codex.package} -c 'forced_login_method=\"chatgpt\"'"
        + " exec-server --concurrent-requests 32"
        + " --remote https://codex-cloud-environments.chatgpt.com/api"
        + " --environment-id \${CODEX_ENVIRONMENT_ID}";
      Restart = "always";
      RestartSec = 5;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
