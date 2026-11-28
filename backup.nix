{
  config,
  pkgs,
  ...
}: let
  nasHost = "192.168.2.20";
  nasUser = "backup-user";
  repo = "sftp:${nasUser}@${nasHost}:/mnt/tank/backup/min";

  sshKey = config.age.secrets."restic-ssh-key".path;

  dumpDir = "/var/backup/postgresql";
in {
  # ---------------------------------------------------------------------------
  # Backups.
  #
  # The old host had NONE. No restic, no borg, no rsync, no snapshots, no cron
  # -- nothing in-guest protected the 1.3 GB Dendrite database or the 190 MB
  # OwnTracks store.
  #
  # Target is the TrueNAS SCALE box at 192.168.2.20, reached over Tailscale via
  # the `arrs` subnet router (which advertises 192.168.0.0/16). Round trip is
  # ~35 ms and TCP/22 is already open from this host.
  #
  # KNOWN SINGLE POINT OF FAILURE: `arrs` is the only node on the tailnet
  # advertising any route. If it reboots, this host loses all access to the NAS
  # and backups stop. That is why alerts.nix exists -- the failure is otherwise
  # completely silent. See INVENTORY.md for the fix (advertise the same prefix
  # from nixos-media so Tailscale can fail over).
  # ---------------------------------------------------------------------------

  services.restic.backups.min = {
    repository = repo;
    passwordFile = config.age.secrets."restic-repo-password".path;

    paths = [
      dumpDir

      # NOTE the /var/lib/private prefix. Both dendrite and owntracks-recorder
      # run with DynamicUser=true, which puts their StateDirectory under
      # /var/lib/private/<name> and leaves /var/lib/<name> as a symlink to it.
      # restic archives the symlink rather than following it, so backing up the
      # friendly path would silently capture nothing. (This exact trap is
      # documented in nixos-media/AGENTS.md.)
      "/var/lib/private/owntracks-recorder/store"
      "/var/lib/private/dendrite"
    ];

    # Deliberately NOT backed up: /nix (reproducible from the flake), /etc
    # (likewise), and the system itself. The flake is the backup for those --
    # that is the point of this whole exercise.
    exclude = [
      "*.tmp"
      "**/.cache"
    ];

    initialize = true;

    extraOptions = [
      # restic shells out to ssh for the sftp backend. The identity has to be
      # named explicitly because this runs as root with no ~/.ssh, and
      # accept-new means the first connection pins the NAS host key rather than
      # either failing or trusting a changed one later.
      "sftp.command='${pkgs.openssh}/bin/ssh -i ${sshKey} -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/var/lib/restic/known_hosts ${nasUser}@${nasHost} -s sftp'"
    ];

    # Dump PostgreSQL to a file first. Only the `dendrite` database holds data
    # -- the eight dendrite_* databases the old create_db.sh made were left
    # empty at 8401 kB each once global.database was set.
    #
    # A logical dump rather than a file copy means the restore is not tied to
    # the PostgreSQL major version, which matters because the source is an
    # ancient postgres:14 container and the destination is whatever 26.05 ships.
    backupPrepareCommand = ''
      ${pkgs.coreutils}/bin/mkdir -p ${dumpDir}
      ${pkgs.coreutils}/bin/chmod 0700 ${dumpDir}
      ${pkgs.util-linux}/bin/runuser -u postgres -- \
        ${config.services.postgresql.package}/bin/pg_dump --clean --if-exists dendrite \
        | ${pkgs.zstd}/bin/zstd -T0 -19 -o ${dumpDir}/dendrite.sql.zst -f
    '';

    backupCleanupCommand = ''
      ${pkgs.coreutils}/bin/rm -f ${dumpDir}/dendrite.sql.zst
    '';

    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      # Spread off the top of the hour; nothing else runs here, but a NAS
      # serving several hosts appreciates it.
      RandomizedDelaySec = "30m";
    };

    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 6"
    ];
  };

  age.secrets."restic-ssh-key".file = ./secrets/restic-ssh-key.age;

  systemd.tmpfiles.settings.restic-min = {
    "/var/lib/restic"."d" = {
      mode = "0700";
      user = "root";
      group = "root";
    };
    "${dumpDir}"."d" = {
      mode = "0700";
      user = "root";
      group = "root";
    };
  };

  # Useful for `restic snapshots` / `restic restore` by hand. The wrapper the
  # module generates (restic-min) already carries the repo and password.
  environment.systemPackages = [pkgs.restic];
}
