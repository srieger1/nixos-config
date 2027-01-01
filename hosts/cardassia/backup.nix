# Backups, taken over from the scripts on cardassia-old (12/2026):
#   - backup-mirror: plain rsync copies of the big shares on the backup disk
#   - borg: everything important, to the backup disk AND to a Hetzner storage
#     box, continuing the existing repos (chunks are deduplicated against the
#     old archives, nothing is uploaded twice)
#   - restic: system + service data only, to the storage box
# Mount old versions: `borg-job-local mount ::ARCHIVE /mnt` or
# `restic-hetzner mount /mnt` (both wrappers know repo and passphrase).
#
# Archives are named cardassia-local-* / cardassia-hetzner-* and only those get
# pruned. The cardassia-old-* archives stay until deleted by hand.
{ config, lib, pkgs, private, ... }:

let
  box = "${private.backup.storageBoxUser}.your-storagebox.de";
  sshCommand = "ssh -p 23 -i ${config.sops.secrets.storagebox_ssh_key.path} -o IdentitiesOnly=yes";

  systemPaths = [
    "/etc"
    "/home"
    "/root"
    "/var/backup" # postgres + vaultwarden dumps, Home Assistant backups (samba.nix)
    "/var/lib"
  ];

  systemExcludes = [
    "/home/*/.cache"
    "/root/.cache"
    "/var/lib/containers" # images, pulled again
    "/var/lib/loki" # logs and metrics: large, changing all the time, expendable
    "/var/lib/prometheus2"
    "/var/lib/postgresql" # raw DB files; the dump in /var/backup is consistent
    "/var/lib/private/atticd" # binary cache, can be rebuilt
    "/var/lib/systemd/coredump"
  ];

  dataMounts = [ "/media/share" "/media/backup" "/media/userdata" ];

  borgJob = {
    paths = systemPaths ++ [
      "/media/userdata/flex"
      "/media/userdata/${private.sambaSecondUser.name}"
      # only on the backup disk
      "/media/backup/home"
      "/media/backup/developer"
      "/media/backup/HS-Fulda-Archiv"
      "/media/backup/Veröffentlichungen"
    ] ++ private.backup.extraBorgPaths;
    exclude = systemExcludes;
    doInit = false; # both repos exist; never create an empty one by accident
    compression = "lz4";
    extraCreateArgs = [ "--stats" "--exclude-caches" ];
    # "file changed while we read it" is normal on a running system
    failOnWarnings = false;
    # repos were last used from cardassia-old
    environment.BORG_RELOCATED_REPO_ACCESS_IS_OK = "yes";
    prune.keep = { daily = 7; weekly = 4; monthly = 6; };
    startAt = "*-*-* 02:00:00";
  };
in
{
  sops.secrets = {
    borg_passphrase_local = { };
    borg_passphrase_hetzner = { };
    restic_password = { };
    storagebox_ssh_key = { };
  };

  programs.ssh.knownHosts.storagebox = {
    hostNames = [ "[${box}]:23" ];
    publicKey = private.backup.storageBoxHostKey;
  };

  systemd.services = {
    backup-mirror = {
      description = "Mirror shares to the backup disk";
      startAt = "*-*-* 02:00:00";
      # Without the mounts, --delete would sync empty directories.
      unitConfig.RequiresMountsFor = dataMounts;
      serviceConfig = {
        Type = "oneshot";
        Nice = 10;
        IOSchedulingClass = "idle";
      };
      script = lib.concatMapStringsSep "\n" (m:
        "${lib.getExe pkgs.rsync} -a --delete --force ${lib.escapeShellArgs [ "${m.from}/" m.to ]}"
      ) private.backup.mirrors;
    };

    # Same start time, but strictly one after the other: needs oneshot, for the
    # default type "simple" After= is satisfied as soon as the first job starts.
    # A deploy must not restart a running backup.
    borgbackup-job-local = {
      after = [ "backup-mirror.service" ];
      serviceConfig.Type = "oneshot";
      restartIfChanged = false;
      unitConfig.RequiresMountsFor = dataMounts;
    };
    borgbackup-job-hetzner = {
      after = [ "backup-mirror.service" "borgbackup-job-local.service" ];
      serviceConfig.Type = "oneshot";
      restartIfChanged = false;
      unitConfig.RequiresMountsFor = dataMounts;
    };
  };

  services.borgbackup.jobs = {
    local = borgJob // {
      repo = "/media/backup/borg";
      encryption = {
        mode = "repokey";
        passCommand = "cat ${config.sops.secrets.borg_passphrase_local.path}";
      };
    };
    hetzner = borgJob // {
      repo = "ssh://${private.backup.storageBoxUser}@${box}:23/./backups/cardassia";
      encryption = {
        mode = "repokey";
        passCommand = "cat ${config.sops.secrets.borg_passphrase_hetzner.path}";
      };
      environment = borgJob.environment // { BORG_RSH = sshCommand; };
    };
  };

  services.restic.backups.hetzner = {
    repository = "sftp:${private.backup.storageBoxUser}@${box}:backups/cardassia-restic";
    initialize = false;
    passwordFile = config.sops.secrets.restic_password.path;
    extraOptions = [
      "sftp.command='${sshCommand} ${private.backup.storageBoxUser}@${box} -s sftp'"
    ];
    paths = systemPaths;
    exclude = systemExcludes ++ [ "/var/lib/nextcloud/data" ]; # borg only
    # The tag keeps `forget` away from the snapshots of cardassia-old, which
    # still uses the same repo.
    extraBackupArgs = [ "--tag nixos" "--exclude-caches" "--retry-lock 20m" ];
    pruneOpts = [
      "--tag nixos"
      "--keep-daily 7"
      "--keep-weekly 5"
      "--keep-monthly 6"
      "--retry-lock 20m"
    ];
    checkOpts = [ "--retry-lock 20m" ];
    timerConfig = {
      OnCalendar = "*-*-* 01:30:00"; # after postgresqlBackup (01:15)
      Persistent = true;
    };
  };
}
