{ config, ... }:

let
  username = config.host.user.name;
in
{
  services.openssh = {
    enable = true;
    allowUsers = [ username ];

    # macOS can also grant Remote Login to groups, so restrict sshd itself.
    extraConfig = ''
      AllowUsers ${username}
      AuthenticationMethods publickey
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      PermitRootLogin no
    '';
  };

  # Apple's sshd does not yet support the non-experimental ssh-mldsa44-ed25519 key.
  users.users.${username}.openssh.authorizedKeys.keyFiles = [
    ../../secrets/id-auth-legacy.pub
  ];
}
