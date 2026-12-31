inputs:

let
  inherit (import ../_shared.nix) user_yzx9;
in
inputs.self.lib.mkNixosConfiguration {
  dir = ./.;

  config.host = {
    hostname = "yzx9-ws";
    system = "x86_64-linux";
    user = user_yzx9;

    traits = {
      trusted = true;
      daily = true;
      dev.enable = true;
    };
  };

  config.features = {
    proxy.selfHost.enable = true;

    nvidia.enable = true;

    chatgpt.enable = true;

    docker = {
      enable = true;
      rootless = false;
    };
  };

  host = {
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
