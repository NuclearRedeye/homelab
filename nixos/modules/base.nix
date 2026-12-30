{ config, lib, pkgs, ... }:
let
  # A person's overrides for this host's upgrades, and its record of the last one; see docs/adr/0008-host-upgrade-state-in-local-files.md
  upgradeDir = "/var/lib/homelab/upgrade";
  # A branch or full SHA; shared by the check and the status, so the two can't disagree
  targetPattern = "[A-Za-z0-9._/-]+";

  # systemd ignores a malformed line, so a typo would quietly follow main instead
  checkTarget = pkgs.writeShellScript "check-upgrade-target" ''
    file=${upgradeDir}/target
    [ -e "$file" ] || exit 0
    if [[ "$(< "$file")" =~ ^TARGET=${targetPattern}$ ]]; then exit 0; fi
    echo "$file must hold one line, TARGET=<branch or full SHA>" >&2
    exit 1
  '';

  record = pkgs.writeShellApplication {
    name = "upgrade-record";
    runtimeInputs = [ config.systemd.package pkgs.coreutils pkgs.gnugrep ];
    runtimeEnv = {
      UPGRADE_DIR = upgradeDir;
      CHECK_BROKEN_FILE = config.homelab.upgrades.checkBrokenFile;
    };
    text = builtins.readFile ./upgrade-record.sh;
  };

  k3s = config.services.k3s.enable;
  status = pkgs.writeShellApplication {
    name = "upgrade-status";
    runtimeInputs = [ pkgs.coreutils pkgs.gnused pkgs.jq ] ++ lib.optional k3s config.services.k3s.package;
    runtimeEnv = {
      UPGRADE_DIR = upgradeDir;
      TEXTFILE_DIR = config.homelab.telemetry.textfileDir;
      TARGET_PATTERN = targetPattern;
    } // lib.optionalAttrs k3s { NODE_NAME = config.networking.hostName; };
    text = builtins.readFile ./upgrade-status.sh;
  };
in
{
  # node-exporter serves the upgrade status; upgrade-pool checks the host's pool before each upgrade
  imports = [ ./node-exporter.nix ./upgrade-pool.nix ];

  time.timeZone = "Europe/London";

  services.fstrim.enable = true;

  # Nix settings and housekeeping
  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "@wheel" ];
    min-free = 5368709120; # When < 5GiB free space remains
    max-free = 16106127360; # collect garbage until >=15 GiB is free
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  nix.optimise.automatic = true;

  # Keep local logs short; long-term retention belongs in central logging
  services.journald.extraConfig = ''
    SystemMaxUse=1G
    MaxRetentionSec=7day
    # Daily archives, so retention drops a day at a time, not the whole file (#294)
    MaxFileSec=1day
  '';

  # Admin user: key-only login, no password
  users.users.joel = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keyFiles = [ ../keys/joel.id_rsa.pub ];
  };
  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  # Unattended updates from the public flake. Nothing automerges, so this
  # only ever applies what has already been merged by hand. Each host sets
  # its own dates, so cluster nodes never upgrade at once.
  system.autoUpgrade = {
    enable = true;
    # HACK: Relies on nixpkgs passing the flake unquoted in the upgrade script, so bash expands TARGET
    flake = "github:NuclearRedeye/homelab/\${TARGET:-main}#${config.networking.hostName}";
    operation = "switch";
    randomizedDelaySec = "15min";
    # A host that missed its window waits for the next, rather than upgrading at boot (#504)
    persistent = false;

    # Drops --upgrade, which only means anything for channels. On a flake it
    # is inert and logs a warning on every run.
    upgrade = false;

    # Off unless a host opts in; the k3s nodes do through k3s-reboots.nix.
    # FIXME(#494): Grimlock is headless with no remote console, so its
    # kernel patches need a manual reboot to be applied.
    allowReboot = lib.mkDefault false;
  };

  systemd.tmpfiles.rules = [ "d ${upgradeDir} 0755 root root -" ];

  # "paused" holds the reason; "target" sets TARGET to a branch or full SHA to follow instead of main
  systemd.services.nixos-upgrade = {
    unitConfig.ConditionPathExists = "!${upgradeDir}/paused";
    serviceConfig = {
      EnvironmentFile = "-${upgradeDir}/target";
      ExecStartPre = checkTarget;
      ExecStopPost = "${lib.getExe record} upgrade";
    };
  };

  # Ordered after everything else in the boot, so any unit that failed to start has failed by then,
  # and before an upgrade run at boot, which would otherwise record over the waiting one
  systemd.services.upgrade-record = {
    description = "Complete the record of an upgrade that waited for this boot";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" ];
    before = [ "nixos-upgrade.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe record} boot";
    };
  };

  # Publishes as soon as an override or the record changes
  systemd.paths.upgrade-status = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = upgradeDir;
  };
  # Catches what the folder can't show, such as a deploy by hand, and retries a Node API that was down
  systemd.timers.upgrade-status = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitInactiveSec = "15min";
    };
  };
  systemd.services.upgrade-status = {
    description = "Publish this host's upgrade status";
    # At boot, waits for the record and the Node API, so it can't fail and be counted as a failed upgrade
    after = [ "upgrade-record.service" ] ++ lib.optional k3s "k3s.service";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe status;
      # The copy to the Node retries for up to five minutes
      TimeoutStartSec = "6min";
    };
  };

  assertions = [{
    assertion = lib.hasInfix " --flake ${config.system.autoUpgrade.flake}" config.systemd.services.nixos-upgrade.script;
    message = "nixos-upgrade no longer passes the flake unquoted, so the HACK on system.autoUpgrade.flake won't expand TARGET";
  }];
}
