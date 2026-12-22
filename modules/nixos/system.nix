# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{
  config,
  pkgs,
  lib,
  ...
}:

let
  username = config.my.user.name;
in
{
  # Bootloader.
  boot.loader.systemd-boot.enable = lib.mkDefault true;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;

  # Enable networking
  networking.hostName = config.my.hostname;
  networking.networkmanager.enable = config.my.host.gui; # For GUI host
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  networking.nftables.enable = true;

  # Set your time zone.
  time.timeZone = "Asia/Shanghai";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    openFirewall = true;

    settings = {
      AuthenticationMethods = "publickey";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };

    extraConfig = ''
      StreamLocalBindUnlink yes # automatic removal of stale sockets when connecting to the remote machine.
    '';
  };

  # Define a user account.
  users = {
    defaultUserShell = pkgs.zsh;

    users.root.hashedPassword = "!";

    users.${username} = {
      home = "/home/${username}";
      description = username;
      isNormalUser = true;
      initialPassword = "a1b2c3d4"; # NOTE: Don't forget to set a password with ‘passwd’.
      extraGroups = [
        "wheel"
      ]
      ++ lib.optionals config.networking.networkmanager.enable [ "networkmanager" ];
      # packages = with pkgs; [];

      openssh.authorizedKeys.keyFiles = [
        ../../secrets/id-auth.pub
        ../../secrets/id-auth-legacy.pub
      ];
    };
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "27.05"; # Did you read the comment?
}
