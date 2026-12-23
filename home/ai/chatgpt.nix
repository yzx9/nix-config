{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (pkgs.stdenvNoCC.hostPlatform) isDarwin isLinux;
  inherit (config.my.proxy) http socks5;

  noProxy = "localhost,127.0.0.1,::1";
  proxyEnv = lib.optionalAttrs (http != null) {
    HTTP_PROXY = http;
    HTTPS_PROXY = http;
    ALL_PROXY = http;
    http_proxy = http;
    https_proxy = http;
    all_proxy = http;
    NO_PROXY = noProxy;
    no_proxy = noProxy;
    NODE_USE_ENV_PROXY = "1";
  };
  electronArgs = lib.escapeShellArgs (
    lib.optionals (socks5 != null) [
      "--proxy-server=${socks5}"
      "--proxy-bypass-list=${noProxy}"
      "--disable-quic"
    ]
  );

  app = "${pkgs.chatgpt}/Applications/ChatGPT.app";
  workResources = "$HOME/Library/Application Support/nix-chatgpt/${lib.baseNameOf pkgs.chatgpt.outPath}";
  openEnv = lib.concatStringsSep " " (
    lib.mapAttrsToList (key: value: "--env ${lib.escapeShellArg "${key}=${value}"}") proxyEnv
  );
  chatgptLauncher = pkgs.writeShellApplication {
    name = "chatgpt";
    runtimeEnv = lib.optionalAttrs isLinux proxyEnv;
    # Proxy URLs are literal values, not shell expressions.
    excludeShellChecks = [ "SC2016" ];
    text =
      if isDarwin then
        ''
          open -a "${app}" ${openEnv} \
            --env CODEX_ELECTRON_BUNDLED_PLUGINS_RESOURCES_PATH="${workResources}" \
            --args ${electronArgs} "$@"
        ''
      else
        # The Nixpkgs launcher already sets up writable plugins and Wayland flags.
        ''
          exec ${lib.getExe pkgs.chatgpt} ${electronArgs} "$@"
        '';
  };
in
lib.mkIf (config.my.chatgpt.enable) {
  # Work copies the plugins and rewrites .mcp.json, so it needs a writable
  # source outside the Nix store (numtide/llm-agents.nix#10105).
  home.activation.chatgptWorkResources = lib.mkIf isDarwin (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run mkdir -p -m 700 "${workResources}"
      run ${lib.getExe pkgs.rsync} -rltp --chmod=u+rwX \
        "${app}/Contents/Resources/plugins" "${workResources}/"

      # Repair the executor copy if an earlier launch copied read-only files.
      executor="$HOME/Library/Application Support/Codex/executor-plugins/codex-app-tools"
      if [[ -d "$executor" ]]; then
        run find "$executor" ! -type l ! -perm -0200 -exec chmod u+w {} +
      fi
    ''
  );

  home.packages = [
    # Keep desktop integration without exposing a second bin/ChatGPT or bin/chatgpt.
    (pkgs.linkFarm "chatgpt-applications" (
      if isDarwin then { "Applications/ChatGPT.app" = app; } else { share = "${pkgs.chatgpt}/share"; }
    ))
    chatgptLauncher
  ];
}
