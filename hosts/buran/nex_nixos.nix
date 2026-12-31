{
  config,
  pkgs,
  lib,
  ...
}:

let
  containerProxy = "http://172.17.0.1:${toString config.features.proxy.selfHost.httpPublicPort}";

  # A FILE, not a directory: it is symlinked into a writable config dir
  # below. DOCKER_CONFIG must not point at the store itself — `docker
  # build` makes buildx mkdir $DOCKER_CONFIG/buildx, which is EROFS there.
  runnerDockerConfig = pkgs.writeText "docker-client-config.json" (
    builtins.toJSON {
      proxies.default = {
        httpProxy = containerProxy;
        httpsProxy = containerProxy;

        noProxy = lib.join "," [
          "localhost"
          "127.0.0.1"
          "::1"
          "172.16.0.0/12"

          # Direct access is faster and more reliable
          "deb.debian.org"
          "security.debian.org"
        ];
      };
    }
  );
in
{
  # Fixed user/group so the runner's workspace keeps stable ownership across service restarts
  users.users.github-runner = {
    isSystemUser = true;
    group = "github-runner";

    # NOTE: docker group membership is equivalent to root — acceptable here
    # because this user is dedicated to a single repo's runner and nothing else.
    extraGroups = [ "docker" ];
  };
  users.groups.github-runner = { };

  # Persistent workspace, off the volatile /run tmpfs default
  systemd.tmpfiles.rules = [
    "d /var/lib/github-runner/nex-1-work 0700 github-runner github-runner -"

    # Writable home for the docker client config: outside the wiped workDir
    # (the module's start-time find -delete would remove ~/.docker), with
    # config.json kept declarative as a symlink to a store file.
    "d /var/lib/github-runner/docker-cli-config 0755 github-runner github-runner -"
    "L+ /var/lib/github-runner/docker-cli-config/config.json - - - - ${runnerDockerConfig}"
  ];

  services.github-runners.nex-1 = {
    enable = true;
    url = "https://github.com/yzx9/nex";
    # Keep the existing GitHub registration; renaming it requires a fresh token.
    name = "yzx9-ws-nex-1";
    extraLabels = [ "deploy" ];

    # Keep the file after expiry: NixOS compares it on every start. Supply a
    # fresh token only when registering or changing registration settings.
    tokenFile = "/var/lib/github-runner/nex-registration-token";
    tokenType = "registration";
    replace = true;

    # Move the checkout workspace off /run (tmpfs, RAM-limited, wiped on stop)
    # and pin a fixed user/group (disables DynamicUser).
    workDir = "/var/lib/github-runner/nex-1-work";
    user = "github-runner";
    group = "github-runner";

    extraPackages = [ pkgs.docker ];

    extraEnvironment = {
      # runner / workflow commands themselves use host-local proxy
      http_proxy = config.features.proxy.http;
      https_proxy = config.features.proxy.http;
      no_proxy = "127.0.0.1,localhost,::1";

      # docker CLI launched by this runner uses a dedicated client config.
      # Containers/builds get the HTTP public proxy from config.json.
      DOCKER_CONFIG = "/var/lib/github-runner/docker-cli-config";
    };
  };

  # Containers on docker0 and Compose bridges use the host's public xray inbound.
  networking.firewall.extraInputRules = ''
    ip saddr 172.16.0.0/12 tcp dport ${toString config.features.proxy.selfHost.httpPublicPort} accept
  '';

  systemd.services."github-runner-nex-1" = {
    # Fail before NixOS wipes the runner identity if the token file is missing.
    unitConfig.AssertFileNotEmpty = config.services.github-runners.nex-1.tokenFile;

    # With ProtectSystem=strict, buildx needs explicit write access to DOCKER_CONFIG.
    serviceConfig.ReadWritePaths = [ "/var/lib/github-runner/docker-cli-config" ];
  };

  # Daily workDir cleanup, gated on a 100 GiB size threshold
  systemd.services.github-runner-nex-1-workdir-cleanup = {
    description = "Restart the idle github-runner nex-1 to wipe its workDir when it exceeds 100 GiB";
    after = [ "github-runner-nex-1.service" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.systemd}/bin/systemctl is-active --quiet github-runner-nex-1.service || exit 0
      size_mib=$(${pkgs.coreutils}/bin/du -sm ${config.services.github-runners.nex-1.workDir} | ${pkgs.coreutils}/bin/cut -f1)
      echo "workDir at ''${size_mib} MiB"
      if (( size_mib <= 100 * 1024 )); then
        echo "workDir within 100 GiB, nothing to clean"
        exit 0
      fi
      if ${pkgs.procps}/bin/pgrep -u github-runner -f 'Runner.Worker' > /dev/null; then
        echo "job in flight (Runner.Worker running), skipping this round"
        exit 0
      fi
      echo "workDir over 100 GiB and runner idle, restarting to wipe workDir"
      ${pkgs.systemd}/bin/systemctl restart github-runner-nex-1.service
    '';
  };

  systemd.timers.github-runner-nex-1-workdir-cleanup = {
    wantedBy = [ "timers.target" ];

    # Daily at 04:37, clear of the daily nix-gc run at 03:15
    timerConfig = {
      OnCalendar = "*-*-* 06:37:00";
      Persistent = true;
    };
  };
}
