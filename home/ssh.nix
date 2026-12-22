{ config, lib, ... }:

let
  concatKnownHostsWithSuffix =
    hosts:
    lib.concatStringsSep " " (
      lib.concatMap (host: [
        "${host}"
        "${host}-lan"
        "${host}-frp"
      ]) hosts
    );

  legacy = [ config.age.secrets.id-auth-legacy.path ];
  # TODO: Keep the old key second until all servers have received the new public key.
  preferred = legacy ++ [ config.age.secrets.id-auth.path ];

  mkSettingsForHost = user: identityFile: {
    inherit user identityFile;
    identitiesOnly = "yes";
  };

  mkSettingsForHosts = hosts: user: identityFile: {
    "${concatKnownHostsWithSuffix hosts}" = mkSettingsForHost user identityFile // {
      forwardAgent = "yes";
    };
  };
in
lib.mkMerge [
  {
    age.secrets = {
      ssh-config = {
        enable = config.my.host.personal;
        file = ../secrets/ssh-config.age;
        path = "${config.home.homeDirectory}/.ssh/config-agenix";
      };

      id-auth = {
        enable = config.my.host.trusted;
        file = ../secrets/id-auth.age;
        path = "${config.home.homeDirectory}/.ssh/id_auth";
        mode = "400";
      };

      id-auth-legacy = {
        enable = config.my.host.trusted;
        file = ../secrets/id-auth-legacy.age;
        path = "${config.home.homeDirectory}/.ssh/id_auth_legacy";
        mode = "400";
      };
    };

    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;

      settings = {
        "*" = {
          AddKeysToAgent = "yes";
          ForwardAgent = false;
          ForwardX11 = false;
          ServerAliveInterval = 0;
          ServerAliveCountMax = 3;
        };

        "github.com ssh.github.com" = lib.mkIf (config.my.proxy.socks5Port != null) {
          ProxyCommand = "nc -v -x 127.0.0.1:${toString config.my.proxy.socks5Port} %h %p";
          TCPKeepAlive = "yes";
        };

        "github.com" = {
          HostName = "github.com";
          User = "git";
        };

        "ssh.github.com" = {
          HostName = "ssh.github.com";
          Port = 443;
          User = "git";
        };
      };
    };
  }

  (lib.mkIf config.my.host.personal {
    home.file.".ssh/id_auth.pub".source = ../secrets/id-auth.pub;
    home.file.".ssh/id_auth_legacy.pub".source = ../secrets/id-auth-legacy.pub;

    programs.ssh = {
      includes = lib.optional config.my.host.personal config.age.secrets.ssh-config.path;

      settings = {
        "yzx9-pie yzx9-pie-lan" = mkSettingsForHost config.my.user.name legacy;

        "yzx9-ws-lan".HostName = "10.6.141.235";
        "yzx9-rpi5-lan".HostName = "10.6.141.234";
        "yzx9-pie-lan".HostName = "10.6.141.239";
        "yzx9-r6s-lan".HostName = "10.6.141.236";

        "cvcd-gpu0 cvcd-gpu1".ProxyJump = "yzx9-rpi5";
        "cvcd-gpu0-frp cvcd-gpu1-frp".ProxyJump = "yzx9-rpi5-frp";
      }
      // (lib.genAttrs [ "yzx9-ws" "yzx9-rpi5" "yzx9-pie" "yzx9-r6s" "cvcd-router0" ] (HostName: {
        inherit HostName;
      }))
      // (mkSettingsForHosts [
        "yzx9-ws"
        "yzx9-rpi5"
        "yzx9-r6s"
        "cvcd-router0"
      ] config.my.user.name preferred)
      // (mkSettingsForHosts [ "cvcd-gpu0" "cvcd-gpu1" ] "yzx" legacy);
    };
  })
]
