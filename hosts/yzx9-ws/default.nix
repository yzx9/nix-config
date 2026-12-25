inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkNixosConfiguration {
  config.my = {
    hostname = "yzx9-ws";
    type = "nixos";
    system = "x86_64-linux";
    user = user_yzx9;

    proxy.selfHost.enable = true;

    nvidia.enable = true;
  };

  config.host.traits = {
    trusted = true;
    daily = true;
    dev.enable = true;
  };

  config.features = {
    chatgpt.enable = true;

    docker = {
      enable = true;
      rootless = false;
    };
  };

  home.imports = [
    ./codex-app-server.nix
    ./codex-exec-server.nix
  ];

  host = {
    imports = [
      # Include the results of the hardware scan.
      ./hardware-configuration.nix

      ./networking.nix
      ./nex.nix
      ./signoz.nix
      ./swap.nix
      ./xorg.nix
    ];

    # enable binfmt QEMU
    boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

    # The builder can only run nix-daemon --stdio, not a login shell.
    nix.sshServe = {
      enable = true;
      protocol = "ssh-ng";
      keys = [ "restrict ${inputs.nixpkgs.lib.fileContents ../../secrets/id-builder.pub}" ];
    };

    # Start the user manager at boot, before any SSH login.
    users.users.${user_yzx9.name}.linger = true;

    # used by codex remote control
    systemd.tmpfiles.rules = [
      "L /bin/cat - - - - /run/current-system/sw/bin/cat"
    ];
  };
}
