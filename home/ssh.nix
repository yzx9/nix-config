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

  mkSettingsForHosts = hosts: user: {
    "${concatKnownHostsWithSuffix hosts}" = mkSettingsForHost user;
  };

  mkSettingsForHost = user: {
    inherit user;
    forwardAgent = "yes";
    identityFile = "~/.ssh/id_auth";
    identitiesOnly = "yes";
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

    settings = lib.mkMerge [
      {
        "*" = {
          AddKeysToAgent = "yes";
          ForwardAgent = false;
          ForwardX11 = false;
          ServerAliveInterval = 0;
          ServerAliveCountMax = 3;
        };

        "github.com" = {
          HostName = "github.com";
          User = "git";
          ProxyCommand = proxyCommand;
          TCPKeepAlive = "yes";
        };

        "ssh.github.com" = {
          HostName = "ssh.github.com";
          Port = 443;
          User = "git";
          ProxyCommand = proxyCommand;
          TCPKeepAlive = "yes";
        };

        "yzx9-pie" = mkSettingsForHost config.my.user.name;
      }

      {
        "yzx9-ws-lan".HostName = "10.6.141.235";
        "yzx9-rpi5-lan".HostName = "10.6.141.234";
        "yzx9-pie-lan".HostName = "10.6.141.236";
        "yzx9-r6s-lan".HostName = "10.6.141.236";

        "cvcd-gpu0 cvcd-gpu1".ProxyJump = "yzx9-rpi5";
        "cvcd-gpu0-frp cvcd-gpu1-frp".ProxyJump = "yzx9-rpi5-frp";
      }

      (lib.optionalAttrs config.my.host.personal (
        lib.genAttrs [ "yzx9-ws" "yzx9-rpi5" "yzx9-pie" "yzx9-r6s" "cvcd-router0" ] (HostName: {
          inherit HostName;
        })
      ))

      (lib.optionalAttrs config.my.host.personal (
        mkSettingsForHosts [ "yzx9-ws" "yzx9-rpi5" "yzx9-r6s" "cvcd-router0" ] config.my.user.name
      ))

      (lib.optionalAttrs config.my.host.personal (mkSettingsForHosts [ "cvcd-gpu0" "cvcd-gpu1" ] "yzx"))
    ];
  };
}
