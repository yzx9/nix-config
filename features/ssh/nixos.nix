{ config, ... }:

let
  username = config.host.user.name;
in
{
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

  users.users.${username}.openssh.authorizedKeys.keyFiles = [
    ../../secrets/id-auth.pub
  ];
}
