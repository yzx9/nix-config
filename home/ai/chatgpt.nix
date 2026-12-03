{
  config,
  pkgs,
  lib,
  ...
}:

let
  genEnv = key: value: "--env \"${key}=${value}\"";
  genEnvs = value: keys: lib.concatStringsSep " " (lib.map (key: genEnv key value) keys);

  proxyEnvs = genEnvs config.my.proxy.http [
    "HTTP_PROXY"
    "HTTPS_PROXY"
    "ALL_PROXY"
    "http_proxy"
    "https_proxy"
    "all_proxy"
  ];

  noProxy = "localhost,127.0.0.1,::1";
  noProxyEnvs = genEnvs noProxy [
    "NO_PROXY"
    "no_proxy"
  ];

  app = "${pkgs.chatgpt}/Applications/ChatGPT.app";
  workResources = "$HOME/Library/Application Support/nix-chatgpt/${lib.baseNameOf pkgs.chatgpt.outPath}";
  chatgptLauncher = pkgs.writeShellApplication {
    name = "chatgpt";
    text = ''
      open -a "${app}" ${proxyEnvs} ${noProxyEnvs} \
        --env CODEX_ELECTRON_BUNDLED_PLUGINS_RESOURCES_PATH="${workResources}" \
        --env NODE_USE_ENV_PROXY=1 \
        --args \
        --proxy-server="${config.my.proxy.socks5}" \
        --proxy-bypass-list='${noProxy}' \
        --disable-quic \
        "$@"
    '';
  };
in
lib.mkIf (config.my.host.gui && config.my.host.daily && pkgs.stdenvNoCC.hostPlatform.isDarwin) {
  # Work copies the plugins and rewrites .mcp.json, so it needs a writable
  # source outside the Nix store (numtide/llm-agents.nix#10105).
  home.activation.chatgptWorkResources = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p -m 700 "${workResources}"
    run ${lib.getExe pkgs.rsync} -rltp --chmod=u+rwX \
      "${app}/Contents/Resources/plugins" "${workResources}/"

    # Repair the executor copy if an earlier launch copied read-only files.
    executor="$HOME/Library/Application Support/Codex/executor-plugins/codex-app-tools"
    if [[ -d "$executor" ]]; then
      run find "$executor" ! -type l ! -perm -0200 -exec chmod u+w {} +
    fi
  '';

  home.packages = [
    # Expose the bundle, but not bin/ChatGPT (collides with our launcher on macOS).
    (pkgs.linkFarm "chatgpt-applications" {
      "Applications/ChatGPT.app" = app;
    })

    chatgptLauncher
  ];
}
