{ config, lib, pkgs, ... }:
let
  # A person's overrides for this host's upgrades; see docs/adr/0008-host-upgrade-state-in-local-files.md
  upgradeDir = "/var/lib/homelab/upgrade";
in
{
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
    # HACK: relies on nixpkgs passing the flake unquoted in the upgrade script, so bash expands TARGET
    flake = "github:NuclearRedeye/homelab/\${TARGET:-main}#${config.networking.hostName}";
    operation = "switch";
    randomizedDelaySec = "15min";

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
    serviceConfig.EnvironmentFile = "-${upgradeDir}/target";
  };
}
