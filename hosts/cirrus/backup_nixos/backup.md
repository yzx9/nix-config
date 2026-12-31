# cirrus backup runbook

The Borg archive prefix (`yzx9-rpi5-root-`) and OneDrive repository path
(`Backups/yzx9-rpi5/restic`) retain the original host name for continuity.

Two independent backup paths run in parallel from this host:

```text
FreshRSS (consistent DB export + data dir) ─┐
                                            ├─ Borg  -> NAS   //nas/home/backup   (daily 00:00)
Trilium backup subdir ─────────────────────┘
                                            └─ restic -> OneDrive (rclone)         (daily ~02:00, opt-in)
```

## Scope and limits

- Covered: FreshRSS data dir (SQLite is excluded, a consistent export runs
  first) and Trilium's `backup/` subdir only.
- NOT covered: Radicale collections, Readeck, MariaDB, PostgreSQL
  (Atuin), system config. The Borg job has a matching TODO.
- Neither job sends failure notifications yet — check `journalctl` (see
  "Monitoring"). This is the biggest known gap.
- Trilium's own backup generation is not coordinated: if Trilium stops
  producing backups, both jobs happily archive stale files.

## Shared export lock

`/run/backup-export/lock` (tmpfiles-managed, root 0600) serializes the two
jobs around the FreshRSS export, because a backup must never read while an
export is rewriting those files.

- Borg holds the lock via `exec 9>…; flock 9` for its whole script
  (export → create → prune → compact), waiting up to 65 min.
- The OneDrive job's restic wrapper is `flock --close … worker`; the flock
  parent holds the lock for export + upload, waiting up to 5 min. The whole
  cloud job is capped at 60 min (`TimeoutStartSec`) so the NAS job never
  waits past its own deadline.
- Consequence: if the Borg run is still holding the lock at ~02:00 (slow
  night, big changes), the cloud job fails that night and retries the next
  day. If this happens regularly, move `OnCalendar` further out or widen the
  cloud lock wait in `backup-onedrive.nix`.

## OneDrive bring-up (manual, in order)

Nothing below is automated or done by this repo; all of it needs explicit
human action on the Pi (or another trusted machine for the OAuth step).

1. Provision credentials into `/var/lib/restic-onedrive` (the directory is
   created by tmpfiles once the module is enabled):

   ```sh
   sudo install -d -m 700 /var/lib/restic-onedrive

   # restic repo password; keep a copy OFF this host (password manager).
   # Losing it means losing the cloud backups.
   sudo sh -c 'umask 077; head -c 32 /dev/urandom | base64 > /var/lib/restic-onedrive/repository-password'

   # rclone config with a remote named exactly "onedrive".
   # Interactive: sudo nix shell nixpkgs#rclone -c rclone config   (needs a browser)
   # Headless:    authorize on a machine with a browser:
   #              rclone authorize "onedrive"   then paste the token block
   #              into a [onedrive] section of the config file.
   sudo install -m 600 <rclone.conf> /var/lib/restic-onedrive/rclone.conf
   ```

   The config file must stay writable where it is: rclone refreshes its
   OAuth token in place, so never replace it from a read-only copy on a
   schedule and never move it into the Nix store.

2. Enable the job: set `my.backup.onedrive.enable = true;` in the host config
   and deploy. Until both credential files exist the timer fires but the
   service skips (`ConditionPathExists`), it does not fail.

3. Initialize the repository once, manually (the service never runs `init`):

   ```sh
   sudo env RCLONE_CONFIG=/var/lib/restic-onedrive/rclone.conf \
     restic -r rclone:onedrive:Backups/yzx9-rpi5/restic \
     --password-file /var/lib/restic-onedrive/repository-password init
   ```

4. First run and check:

   ```sh
   sudo systemctl start restic-backups-onedrive.service
   journalctl -u restic-backups-onedrive.service -e
   sudo env RCLONE_CONFIG=... restic -r rclone:... --password-file ... snapshots
   ```

5. Restore drill (to a scratch dir, then compare):

   ```sh
   sudo env RCLONE_CONFIG=... restic -r rclone:... --password-file ... \
     restore latest --target /tmp/restic-restore-test
   ```

Only after step 5 passes is the off-site copy real. Until then treat the
feature as "deployed, not verified".

## Retention (not enabled yet)

Suggested policy once the repo has some history — add to `pruneOpts` in
`backup-onedrive.nix` after review, as a deliberate change:

```nix
pruneOpts = [ "--keep-daily 7" "--keep-weekly 4" "--keep-monthly 6" ];
```

`forget --prune` deletes data; the NixOS module runs it after every backup
once `pruneOpts` is non-empty. Until it is set, snapshots accumulate
unbounded — check OneDrive quota when enabling.

## Monitoring

- No alerting is wired up (no notification platform exists in this repo yet).
- Manual freshness check:

  ```sh
  systemctl list-timers 'borgbackup-*' 'restic-*'
  journalctl -u borgbackup-job-root.service --since -7d | tail
  journalctl -u restic-backups-onedrive.service --since -7d | tail
  ```

## Rollback

- Disable the cloud job: `my.backup.onedrive.enable = false;` + redeploy.
  The OneDrive repo and all snapshots stay untouched.
- The Borg job is unchanged by the OneDrive work except for the lock lines;
  reverting the two commits (or the lock block) restores the previous
  behavior exactly.

## Migration TODO ( Borg -> restic )

`backup-borg.nix` carries the TODO. Plan: stand up restic->NAS as a third target,
verify restores from BOTH restic repos, only then stop the Borg timer. The
Borg repository and its history are never auto-converted or pruned during
migration.
