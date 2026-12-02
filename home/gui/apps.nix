{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (pkgs.stdenvNoCC.hostPlatform) isDarwin;
in
lib.mkIf config.my.host.gui {
  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages =
    with pkgs;
    lib.optionals isDarwin [
      stats # system monitor in your menu bar
      maccy # clipboard manager
      # scroll-reverser # reverse the direction of scrolling
    ]
    ++ lib.optionals config.my.host.daily (
      [
        super-productivity # task management
        dbeaver-bin # SQL client
        trilium-desktop # note taking app
        zotero # reference manager, with two plugins: zotero-better-bibtex, zotmoov ({%w}/{%y})

        meshlab # 3D mesh processing

        # design
        # openscad # 3D parametric design
        # blender # 3D design
        inkscape # SVG design, broken on darwin: #383860
      ]
      ++ lib.optionals isDarwin (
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
        [
          yzx9.vaa3d-x # only support darwin now

          # Expose the bundle, but not bin/ChatGPT (collides with our launcher on macOS).
          (pkgs.linkFarm "chatgpt-applications" {
            "Applications/ChatGPT.app" = "${pkgs.chatgpt}/Applications/ChatGPT.app";
          })
          (mkAppWithProxy "chatgpt" "${pkgs.chatgpt}/Applications/ChatGPT.app")
        ]
      )
    );
}
