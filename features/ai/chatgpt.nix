{ config, lib, ... }:

{
  options.features.chatgpt.enable = lib.mkEnableOption "ChatGPT desktop application" // {
    default = config.features.traits.daily && config.features.traits.gui;
  };

  config.home =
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

      # Computer Use needs a writable app bundle when staging helper updates.
      launchApp = "${config.home.homeDirectory}/${config.targets.darwin.copyApps.directory}/ChatGPT.app";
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
              open -a ${lib.escapeShellArg launchApp} ${openEnv} \
                --args ${electronArgs} "$@"
            ''
          else
            # The Nixpkgs launcher already sets up writable plugins and Wayland flags.
            ''
              exec ${lib.getExe pkgs.chatgpt} ${electronArgs} "$@"
            '';
      };
    in
    lib.mkIf config.features.chatgpt.enable {
      home.packages = [
        # Keep desktop integration without exposing a second bin/ChatGPT or bin/chatgpt.
        (pkgs.linkFarm "chatgpt-applications" (
          if isDarwin then
            { "Applications/ChatGPT.app" = "${pkgs.chatgpt}/Applications/ChatGPT.app"; }
          else
            { share = "${pkgs.chatgpt}/share"; }
        ))
        chatgptLauncher
      ];
    };
}
