{ config, pkgs, ... }:

let
  virtualHost = "freshrss";
  proxy = "127.0.0.1:${toString config.features.proxy.selfHost.httpPublicPort}";
in
{
  age.secrets."freshrss-pwd" = {
    file = ../../secrets/freshrss-pwd.age;
    owner = config.services.freshrss.user;
    group = config.users.users.${config.services.freshrss.user}.group;
  };

  services.freshrss = {
    inherit virtualHost;

    enable = true;
    internalHostAllowlist = [ proxy ];
    baseUrl = "127.0.0.1";
    defaultUser = config.host.user.name;
    passwordFile = config.age.secrets."freshrss-pwd".path;

    extensions = [
      (pkgs.freshrss-extensions.buildFreshRssExtension {
        FreshRssExtUniqueId = "readeck-button";
        pname = "xExtension-readeck-button";
        version = "0.14";
        src = pkgs.fetchFromGitHub {
          owner = "Joedmin";
          repo = "xExtension-readeck-button";
          tag = "0.14";
          hash = "sha256-f+PwifmLXzVOCyVivgP/E8Rmjv03TES3LX2GO6n8uM0=";
        };
      })
    ];
  };

  services.nginx.virtualHosts.${virtualHost} = {
    listen = [
      {
        addr = "127.0.0.1";
        port = 4080;
      }
    ];
    # forceSSL = true;
  };

  systemd.services.freshrss-config = {
    # `passwordFile` is consumed by the `freshrss-config` oneshot service.
    restartTriggers = [ "${config.age.secrets."freshrss-pwd".file}" ];

    # Apply after both install and reconfigure, without persisting extra defaults.
    postStart = ''
      ${pkgs.php}/bin/php <<'PHP'
      <?php
      require 'constants.php';
      require 'lib/lib_rss.php';

      Minz_Configuration::register('system', DATA_PATH . '/config.php');
      $config = Minz_Configuration::get('system');
      $options = $config->param('curl_options', []);
      $options[CURLOPT_PROXYTYPE] = CURLPROXY_HTTP;
      // FreshRSS checks the allowlist against CURLOPT_PROXY alone.
      $options[CURLOPT_PROXY] = '${proxy}';
      unset($options[CURLOPT_PROXYPORT]);

      if ($options !== $config->param('curl_options', [])) {
          $config->curl_options = $options;
          if (!$config->save()) {
              throw new RuntimeException('Failed to save FreshRSS proxy settings');
          }
      }
      PHP
    '';
  };
}
