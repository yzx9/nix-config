# Off-site restic backup to OneDrive via rclone, running in parallel with the
# Borg -> NAS job in ./backup.nix.
#
# Scope (same as the Borg job): the FreshRSS data dir (with a consistent DB
# export taken under the shared export lock) and Trilium's backup subdir only.
# This is NOT a whole-system backup; the other services on this host are not
# covered yet.
#
# Disabled by default. Bring-up (OAuth config, repo init, first run, restore
# drill) and rollback are documented in ./backup.md.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.backup.onedrive;

  inherit (config.services) freshrss trilium-server;

  # Deliberately plain runtime paths: secrets must never enter the Nix store,
  # and the rclone config must stay writable so OAuth token refreshes persist
  # (a fresh /run/agenix file would be clobbered on every activation).
  stateDir = "/var/lib/restic-onedrive";
  passwordFile = "${stateDir}/repository-password";
  rcloneConfigFile = "${stateDir}/rclone.conf";

  # Shared with the Borg preHook in ./backup.nix. The lock covers export +
  # upload so the two jobs never interleave a FreshRSS export with a backup
  # run reading those files.
  lockFile = "/run/backup-export/lock";

  # Bound the cloud job so a hung upload cannot block the nightly NAS backup
  # forever. The Borg side waits a little longer than the cloud job's total
  # runtime cap (keep in sync with ./backup.nix).
  cloudLockWaitSeconds = 300;
  cloudJobTimeout = "60m";

  # FreshRSS export + the real restic, run while the flock parent process
  # holds the shared lock (--close keeps the lock fd out of this child).
  worker = pkgs.writeShellScript "restic-onedrive-worker" ''
    set -eu

    # Fail loudly on bad credentials, but never print their contents.
    for f in ${passwordFile} ${rcloneConfigFile}; do
      test -s "$f" || { echo "backup-onedrive: $f is missing or empty" >&2; exit 1; }
      test "$(stat -c %a "$f")" = 600 || { echo "backup-onedrive: $f must be mode 0600" >&2; exit 1; }
      test "$(stat -c %U "$f")" = root || { echo "backup-onedrive: $f must be owned by root" >&2; exit 1; }
    done

    # Same consistent FreshRSS DB export as the Borg preHook. The php shebang
    # is an absolute store path, so no PATH setup is needed here.
    DATA_PATH=${freshrss.dataDir} ${freshrss.package}/cli/db-backup.php

    exec ${lib.getExe pkgs.restic} "$@"
  '';

  # Service-private restic "package": only the backup subcommand is allowed.
  # The flock parent holds the lock until the worker exits, which covers
  # export + upload without relying on fd inheritance across ExecStart.
  resticWithExportLock = pkgs.writeShellScriptBin "restic" ''
    set -eu
    if [ "''${1:-}" != backup ]; then
      echo "backup-onedrive: this wrapper only supports the 'backup' subcommand" >&2
      exit 2
    fi
    exec ${lib.getExe' pkgs.util-linux "flock"} \
      --exclusive --wait ${toString cloudLockWaitSeconds} --close \
      ${lockFile} ${worker} "$@"
  '';
in
{
  options.my.backup.onedrive.enable =
    lib.mkEnableOption "off-site restic backup to OneDrive via rclone";

  config = lib.mkIf cfg.enable {
    # No secrets are committed: both files are provisioned manually (see
    # ./backup.md) before this module is enabled.
    systemd.tmpfiles.rules = [ "d ${stateDir} 0700 root root -" ];

    services.restic.backups.onedrive = {
      repository = "rclone:onedrive:Backups/yzx9-rpi5/restic";
      inherit passwordFile rcloneConfigFile;

      package = resticWithExportLock;
      user = "root";

      paths = [
        freshrss.dataDir
        "${trilium-server.dataDir}/backup"
      ];
      exclude = [
        # Parity with the Borg job: rely on the consistent export above
        # instead of the live SQLite file.
        "${freshrss.dataDir}/cache"
        "${freshrss.dataDir}/users/*/db.sqlite"
      ];

      # Bring-up is manual: no repo init, no forget/prune, no check from this
      # unit. Retention is added later and deliberately (see ./backup.md).
      initialize = false;
      pruneOpts = [ ];
      runCheck = false;
      createWrapper = false;

      timerConfig = {
        # Host timezone (Asia/Shanghai); staggered after the Borg job.
        OnCalendar = "*-*-* 02:00:00";
        RandomizedDelaySec = "15m";
        Persistent = true;
      };
    };

    systemd.services."restic-backups-onedrive" = {
      # Skip quietly (not fail) while credentials are not provisioned yet.
      unitConfig.ConditionPathExists = [
        passwordFile
        rcloneConfigFile
      ];
      serviceConfig = {
        TimeoutStartSec = cloudJobTimeout; # Type=oneshot: bounds the run
        TimeoutStopSec = "60s"; # KillMode stays control-group: kill the whole job
      };
    };
  };
}
