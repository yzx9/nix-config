{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (pkgs.stdenvNoCC.hostPlatform) isDarwin;
in
lib.mkMerge [
  {
    # The home.packages option allows you to install Nix packages into your
    # environment.
    home.packages =
      (with pkgs; [
        # You can also create simple shell scripts directly inside your
        # configuration. For example, this adds a command 'my-hello' to your
        # environment:
        # (pkgs.writeShellScriptBin "my-hello" ''
        #   echo "Hello, ${config.home.username}!"
        # '')

        # shell tools
        # NOTE: override some of the darwin built-in tools
        coreutils
        curl
        gnutar
        gnugrep
        gnused
        # more common shell tools
        rsync
        unzip
        wget
        tree

        just # command runner
        fastfetch # system information tool
        kitty.kitten # always install kitten for terminal control
      ])
      ++ lib.optionals isDarwin (
        with pkgs;
        [
          coreutils-prefixed
        ]
      );

    programs = {
      fd.enable = true; # a simple, fast and user-friendly alternative to {command}`find`
      ripgrep.enable = true; # a line-oriented search tool
    };

    home.shellAliases.j = "just";
  }

  # Daily or dev
  (lib.mkIf (with config.my.host; daily || dev.enable) {
    home.packages = with pkgs; [
      python3
      nodejs
    ];
  })

  # Daily
  (lib.mkIf config.my.host.daily {
    home.packages = with pkgs; [
      # fantastic
      asciiquarium
      cmatrix
      sl

      # misc
      age # encryption tool
      glow # markdown viewer
      ouch # compressing and decompressing
      libqalculate # powerful calculator
    ];

    programs.zoxide.enable = true;
  })

  # Dev
  (lib.mkIf config.my.host.dev.enable {
    home.packages = with pkgs; [
      binutils
      hyperfine # benchmarking tool
    ];

    programs.direnv = {
      enable = true;
      nix-direnv.enable = true;
    };
  })

  # Dev - Nix
  (lib.mkIf config.my.host.dev.nix.enable {
    home.packages = with pkgs; [
      hydra-check # check hydra status

      (nixpkgs-review.override {
        withNom = true;
        withDelta = true;
        withGlow = true;
      })
    ];
  })

  # Dev - Ops
  (lib.mkIf config.my.host.dev.ops.enable {
    home.packages = with pkgs; [
      lsof

      # networking tools
      # iputils
      mtr # a network diagnostic tool
      iperf3 # the ultimate speed test tool
      dnsutils # `dig` + `nslookup`
      ldns # replacement of `dig`, it provide the command `drill`
      socat # replacement of openbsd-netcat
      nmap # a utility for network discovery and security auditing
      ipcalc # it is a calculator for the IPv4/v6 addresses
    ];
  })

  # GUI
  (lib.mkIf config.my.host.gui {
    # The home.packages option allows you to install Nix packages into your
    # environment.
    home.packages =

      lib.optionals isDarwin (
        with pkgs;
        [
          stats # system monitor in your menu bar
          maccy # clipboard manager
          # scroll-reverser # reverse the direction of scrolling
        ]
      );
  })

  # GUI and Daily
  (lib.mkIf (with config.my.host; gui && daily) {
    # The home.packages option allows you to install Nix packages into your
    # environment.
    home.packages =
      (with pkgs; [
        super-productivity # task management
        dbeaver-bin # SQL client
        trilium-desktop # note taking app
        zotero # reference manager, with two plugins: zotero-better-bibtex, zotmoov ({%w}/{%y})

        meshlab # 3D mesh processing

        # design
        # openscad # 3D parametric design
        # blender # 3D design
        inkscape # SVG design, broken on darwin: #383860
      ])
      ++ lib.optionals isDarwin (
        with pkgs;
        [
          yzx9.vaa3d-x # only support darwin now
        ]
      );

    programs.thunderbird.enable = true;
  })
]
