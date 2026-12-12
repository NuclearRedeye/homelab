{ config, lib, pkgs, ... }:
let
  cfg = config.homelab.dockerVolumeBackup;
  host = config.networking.hostName;

  # Pinned so a host only ever sends backups to the real targets
  knownHosts = pkgs.writeText "backup-known-hosts" ''
    192.168.10.10 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDpDwkhyiWAca/ddDrgK9qkYhqZd3wYAc315M6tSJFze
    [${cfg.cloudUser}.your-storagebox.de]:23 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICf9svRenC/PLKIL9nk6K/pxQgoiFC41wTNvoIncOxs
  '';

  # Each host has its own user and folder at both targets
  targets = {
    nas = {
      time = "01:00";
      repoPrefix = "rclone:nas:/Backup/${host}/";
      remote = { HOST = "192.168.10.10"; PORT = "22"; USER = host; };
    };
    # An hour after nas, as in the cluster, so a failure at one target doesn't affect the other
    cloud = {
      time = "02:00";
      # The sub-account sees only its own folder, so paths are relative
      repoPrefix = "rclone:cloud:";
      remote = { HOST = "${cfg.cloudUser}.your-storagebox.de"; PORT = "23"; USER = cfg.cloudUser; };
    };
  };

  # Sets the repository prefix, restic password and rclone remote for one target
  useTarget = ''
    use_target() {
      case $1 in
        ${lib.concatStringsSep "\n    " (lib.mapAttrsToList (name: t:
          "${name}) BACKUP_REPO_PREFIX=${lib.escapeShellArg t.repoPrefix} RESTIC_PASSWORD_FILE=${config.sops.secrets."restic_${name}_password".path}; export ${
            lib.concatStringsSep " " (lib.mapAttrsToList (k: v: "${k}=${lib.escapeShellArg v}") (rcloneEnv name t))
          } ;;"
        ) targets)}
        *) echo "unknown target $1; choose $BACKUP_TARGETS" >&2; return 1 ;;
      esac
      export RESTIC_PASSWORD_FILE
    }
  '';

  # Settings live in each command rather than the unit, so a run by hand gets them too
  mkCommand = name: pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [ config.virtualisation.docker.package pkgs.restic pkgs.rclone pkgs.coreutils pkgs.util-linux pkgs.jq pkgs.gnused config.systemd.package ];
    runtimeEnv = {
      BACKUP_HOST = host;
      # In schedule order, which a run to every target follows
      BACKUP_TARGETS = lib.concatStringsSep "|" (lib.sort (a: b: targets.${a}.time < targets.${b}.time) (lib.attrNames targets));
      RESTIC_CACHE_DIR = "/var/cache/docker-volume-backup";
      # Remotes come from RCLONE_CONFIG_*; this stops rclone hunting for a home directory
      RCLONE_CONFIG = "/dev/null";
      BACKUP_METRICS_DIR = config.homelab.telemetry.textfileDir;
    };
    text = lib.concatStringsSep "\n" [ useTarget (builtins.readFile ./docker-volume-lib.sh) (builtins.readFile ./${name}.sh) ];
  };
  script = mkCommand "docker-volume-backup";

  # rclone reads its remote from RCLONE_CONFIG_<NAME>_* variables, so no config file is needed
  rcloneEnv = name: t: lib.mapAttrs' (k: v: lib.nameValuePair "RCLONE_CONFIG_${lib.toUpper name}_${k}" v) (t.remote // {
    TYPE = "sftp";
    KEY_FILE = config.sops.secrets."backup_${name}_key".path;
    KNOWN_HOSTS_FILE = "${knownHosts}";
    # Go's SSH asks for ECDSA first, which doesn't match the pinned keys (see #174)
    HOST_KEY_ALGORITHMS = "ssh-ed25519";
    # Only SFTP is needed; skip rclone's probe of the remote shell (see #192)
    SHELL_TYPE = "none";
  });

  mkService = name: t: lib.nameValuePair "docker-volume-backup-${name}" {
    description = "Back up labelled Docker volumes to ${name}";
    requires = [ "docker.service" ];
    after = [ "docker.service" "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      CacheDirectory = "docker-volume-backup";
      ExecStart = "${lib.getExe script} --all --target ${name}";
    };
  };

  mkTimer = name: t: lib.nameValuePair "docker-volume-backup-${name}" {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* ${t.time}:00 UTC";
      # Catch up after the host was off, to stay within 24 hours (BAK-003)
      Persistent = true;
    };
  };
in
{
  # Serves each volume's last successful backup (BAK-011)
  imports = [ ./node-exporter.nix ];

  options.homelab.dockerVolumeBackup.cloudUser = lib.mkOption {
    type = lib.types.str;
    example = "u123456-sub1";
    description = "This host's Storage Box sub-account.";
  };

  config = {
    sops.secrets = lib.listToAttrs (lib.concatMap (name: [
      (lib.nameValuePair "backup_${name}_key" { })
      (lib.nameValuePair "restic_${name}_password" { })
    ]) (lib.attrNames targets));

    # Run with sudo, for backing up by hand
    environment.systemPackages = [ script (mkCommand "docker-volume-archive") (mkCommand "docker-volume-restore") ];

    systemd.services = lib.mapAttrs' mkService targets;
    systemd.timers = lib.mapAttrs' mkTimer targets;
  };
}
