{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (pkgs.stdenvNoCC.hostPlatform) isDarwin;
  inherit (config.my.host) daily;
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
    ++ lib.optionals daily [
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
    ++ lib.optionals (daily && isDarwin) [
      yzx9.vaa3d-x # only support darwin now
    ];
}
