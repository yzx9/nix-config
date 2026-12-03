{
  config,
  pkgs,
  lib,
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

  mkAppWithProxy =
    name: appName:
    pkgs.writeShellApplication {
      inherit name;
      text = ''
        open -a ${appName} ${proxyEnvs} ${noProxyEnvs} \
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
  home.packages = [
    # Expose the bundle, but not bin/ChatGPT (collides with our launcher on macOS).
    (pkgs.linkFarm "chatgpt-applications" {
      "Applications/ChatGPT.app" = "${pkgs.chatgpt}/Applications/ChatGPT.app";
    })

    (mkAppWithProxy "chatgpt" "${pkgs.chatgpt}/Applications/ChatGPT.app")
  ];
}
