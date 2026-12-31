{ config, lib, ... }:

let
  withVariants = variants: host: [ host ] ++ lib.map (v: "${host}-${v}") variants;
  concatWithVariants =
    variants: hosts: lib.concatStringsSep " " (lib.concatMap (withVariants variants) hosts);

  legacy = config.age.secrets.id-auth-legacy.path;
  preferred = config.age.secrets.id-auth.path;

  mkSettings = user: identityFile: hosts: variants: {
    "${concatWithVariants variants hosts}" = {
      inherit user identityFile;
      identitiesOnly = "yes";
      forwardAgent = "yes";
    };
  };

  mkSettingsForHosts = mkSettings "yzx9" preferred;
  mkSettingsForLegacyHosts = mkSettings "yzx9" legacy;
  mkSettingsForCvcdHosts = mkSettings "yzx" legacy;
in
lib.mkMerge [
  {
    age.secrets = {
      ssh-config = {
        enable = config.host.traits.personal;
        file = ../../secrets/ssh-config.age;
        path = "${config.home.homeDirectory}/.ssh/config-agenix";
      };

      id-auth = {
        enable = config.host.traits.trusted;
        file = ../../secrets/id-auth.age;
        path = "${config.home.homeDirectory}/.ssh/id_auth";
        mode = "400";
      };

      id-auth-legacy = {
        enable = config.host.traits.trusted;
        file = ../../secrets/id-auth-legacy.age;
        path = "${config.home.homeDirectory}/.ssh/id_auth_legacy";
        mode = "400";
      };
    };

    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;

      settings = {
        "*" = {
          AddKeysToAgent = "no";
          ForwardAgent = false;
          ForwardX11 = false;
          ServerAliveInterval = 0;
          ServerAliveCountMax = 3;
        };

        "github.com ssh.github.com" = lib.mkIf (config.features.proxy.socks5Port != null) {
          ProxyCommand = "nc -v -x 127.0.0.1:${toString config.features.proxy.socks5Port} %h %p";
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

  (lib.mkIf config.host.traits.personal {
    home.file.".ssh/id_auth.pub".source = ../../secrets/id-auth.pub;
    home.file.".ssh/id_auth_legacy.pub".source = ../../secrets/id-auth-legacy.pub;

    programs.ssh = {
      includes = lib.optional config.host.traits.personal config.age.secrets.ssh-config.path;

      settings = {
        "sirocco-lan".HostName = "10.6.141.237";
        "stratus-lan".HostName = "10.6.141.236";
        "yzx9-ws-lan".HostName = "10.6.141.235";
        "yzx9-rpi5-lan".HostName = "10.6.141.234";

        # proxy jump
        "cvcd-gpu0 cvcd-gpu1".ProxyJump = "yzx9-rpi5";
        "sirocco-frp stratus-frp yzx9-ws cvcd-gpu0-frp cvcd-gpu1-frp".ProxyJump = "yzx9-rpi5-frp";
      }
      # tailscale
      // lib.genAttrs [ "celeste" "sirocco" "stratus" "yzx9-ws" "yzx9-rpi5" "cvcd-router0" ] (HostName: {
        inherit HostName;
      })
      # settings
      // mkSettingsForHosts [ "sirocco" "stratus" "yzx9-ws" "yzx9-rpi5" "cvcd-router0" ] [ "lan" "frp" ]
      // mkSettingsForLegacyHosts [ "celeste" ] [ ]
      // mkSettingsForCvcdHosts [ "cvcd-gpu0" "cvcd-gpu1" ] [ "lan" "frp" ];
    };
  })

  (
    let
      agentKeys = [
        config.age.secrets.id-auth.path
        config.age.secrets.id-git.path
        config.age.secrets.id-github.path
      ];
    in
    lib.mkIf config.host.traits.trusted {
      services.ssh-agent.enable = true;

      programs.zsh.initContent = ''
        () {
          [[ -z $SSH_CONNECTION && -S $SSH_AUTH_SOCK ]] || return 0

          local key algo blob comment identities
          local -A loaded

          # Index identities already loaded in the agent.
          identities=$(ssh-add -L) || [[ $? == 1 ]] || return 0
          while read -r algo blob comment; do
            [[ -n $blob ]] && loaded[$blob]=1
          done <<< "$identities"

          # Add missing identities only.
          for key in ${lib.escapeShellArgs agentKeys}; do
            [[ -r $key && -r $key.pub ]] || continue
            read -r algo blob comment < "$key.pub" || continue
            [[ -n $blob ]] || continue
            (( $+loaded[$blob] )) && continue

            ssh-add -q "$key" && loaded[$blob]=1
          done
        }
      '';
    }
  )
]
