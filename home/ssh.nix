{ config, lib, ... }:

let
  ssh = "${config.home.homeDirectory}/.ssh/";
  toSshPath = path: lib.removePrefix ssh path;

  hasProxy = config.my.proxy.socks5Port != null;
  proxyCommand = lib.mkIf hasProxy "nc -v -x 127.0.0.1:${toString config.my.proxy.socks5Port} %h %p";

  concatKnownHostsWithSuffix =
    hosts:
    lib.concatStringsSep " " (
      lib.concatMap (host: [
        "${host}"
        "${host}-lan"
        "${host}-frp"
      ]) hosts
    );

  genKnownHostSettings = hosts: user: {
    "${concatKnownHostsWithSuffix hosts}" = {
      inherit user;
      forwardAgent = "yes";
      identityFile = "~/.ssh/id_auth";
      identitiesOnly = "yes";
    };
  };
in
{
  age.secrets = lib.mkIf config.my.host.personal (
    {
      ssh-config = {
        file = ../secrets/ssh-config.age;
        path = "${ssh}config-agenix";
      };
    }
    // lib.optionalAttrs config.my.host.trusted {
      id-auth = {
        file = ../secrets/id-auth.age;
        path = "${ssh}id_auth";
        mode = "400";
      };
    }
  );

  home.file = lib.mkIf config.my.host.personal {
    ".ssh/id_auth.pub".source = ../secrets/id-auth.pub;
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    includes = lib.optional config.my.host.personal (toSshPath config.age.secrets.ssh-config.path);

    settings = {
      "*" = {
        addKeysToAgent = "yes";
        forwardAgent = false;
        forwardX11 = false;
        serverAliveInterval = 0;
        serverAliveCountMax = 3;
      };

      "github.com" = {
        hostname = "github.com";
        user = "git";
        proxyCommand = proxyCommand;
        TCPKeepAlive = "yes";
      };

      "ssh.github.com" = {
        hostname = "ssh.github.com";
        port = 443;
        user = "git";
        proxyCommand = proxyCommand;
        TCPKeepAlive = "yes";
      };
    }
    // lib.optionalAttrs config.my.host.personal (
      {
        "yzx9-r6s" = {
          hostname = "10.6.141.236";
          # PIE can return to the same IP; pin the two host keys independently.
          hostKeyAlias = "yzx9-r6s";
          user = "yzx9";
          identityFile = "~/.ssh/id_auth";
          identitiesOnly = "yes";
        };

        "cvcd-router0" = {
          hostname = "10.6.141.254";
          hostKeyAlias = "cvcd-router0";
          user = "yzx9";
          identityFile = "~/.ssh/id_auth";
          identitiesOnly = "yes";
        };
      }
      // genKnownHostSettings [ "yzx9-ws" "yzx9-rpi5" "yzx9-pie" ] "yzx9"
      // genKnownHostSettings [ "cvcd-gpu0" "cvcd-gpu1" ] "yzx"
    );
  };
}
