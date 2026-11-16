{ config, pkgs, ... }:

{
  imports = [ ./backup-onedrive.nix ];

  age.secrets.lab-account.file = ../../secrets/lab-account.age;
  age.secrets.backup-passphrase.file = ../../secrets/backup-passphrase.age;

  environment.systemPackages = [ pkgs.cifs-utils ]; # samba

  # See: https://nixos.wiki/wiki/Samba
  fileSystems."/nas/home" = {
    device = "//10.6.18.165/home";
    fsType = "cifs";
    options = [
      # this line prevents hanging on network split
      "x-systemd.automount,noauto,x-systemd.idle-timeout=60,x-systemd.device-timeout=5s,x-systemd.mount-timeout=5s"
      "credentials=${config.age.secrets.lab-account.path}"
    ];
  };

  # Cross-job export lock shared with the OneDrive restic job. /run survives
  # until reboot only; tmpfiles recreates it at boot, and no service deletes
  # it on exit.
  systemd.tmpfiles.rules = [
    "d /run/backup-export 0700 root root -"
    "f /run/backup-export/lock 0600 root root -"
  ];

  # How to test and operate both jobs: see ./backup.md.
  # > sudo systemctl restart borgbackup-job-root
  # > sleep 10
  # > sudo borg list /path/to/repo
  # > sudo borg list /path/to/repo::archive
  #
  # TODO(future): consolidate on restic for both NAS and OneDrive. Only stop
  # this Borg job after restic->NAS and restic->OneDrive each have a verified
  # restore. Keep this repository and its history; never auto-convert or
  # prune it during migration.
  services.borgbackup.jobs.root =
    let
      inherit (config.services) freshrss trilium-server;
    in
    {
      # TODO: backup radicale

      repo = "/nas/home/backup";
      doInit = true;
      compression = "auto,lzma";
      startAt = "daily";

      encryption = {
        mode = "repokey";
        passCommand = "cat ${config.age.secrets.backup-passphrase.path}";
      };

      prune.keep = {
        within = "1d"; # Keep all archives from the last day
        daily = 7;
        weekly = 4;
        monthly = -1; # Keep at least one archive for each month
      };

      readWritePaths = [
        freshrss.dataDir
        # Writable hole for the shared export lock (ProtectSystem=strict).
        "/run/backup-export"
      ];

      preHook = ''
        # Cross-job export lock shared with the OneDrive restic job
        # (./backup-onedrive.nix). The wait must exceed the cloud job's total
        # runtime cap (60m) so the NAS job never gives up first.
        exec 9>/run/backup-export/lock
        ${pkgs.util-linux}/bin/flock --exclusive --wait 3900 9 || {
          echo "could not acquire /run/backup-export/lock within 65min" >&2
          exit 1
        }

        DATA_PATH=${freshrss.dataDir} ${freshrss.package}/cli/db-backup.php
      '';

      paths = [
        # See: https://freshrss.github.io/FreshRSS/en/admins/05_Backup.html
        freshrss.dataDir

        "${trilium-server.dataDir}/backup"
      ];

      # See: https://borgbackup.readthedocs.io/en/stable/usage/help.html#borg-help-patterns
      exclude = [
        "${freshrss.dataDir}/cache"
        "${freshrss.dataDir}/users/*/db.sqlite"
      ];
    };
}
