{ config, lib, pkgs, ... }:
let
  state = pkgs.writeShellApplication {
    name = "k3s-upgrade-state";
    runtimeInputs = [ config.services.k3s.package config.systemd.package pkgs.coreutils pkgs.jq ];
    runtimeEnv.NODE_NAME = config.networking.hostName;
    text = builtins.readFile ./k3s-upgrade-state.sh;
  };
in
{
  # Records a run that left the new generation live; one that left it for the next boot is recorded then.
  # Fails the unit if the record can't be written, so a missing one isn't silent.
  systemd.services.nixos-upgrade.serviceConfig = {
    # Skips the run while this node is paused, or another node's last upgrade failed
    ExecCondition = [ "${lib.getExe state} check" ];
    ExecStopPost = "${lib.getExe state} upgrade";

    # The record waits up to five minutes for the API; the 90s default would cut it short
    TimeoutStopSec = "6min";
  };

  # Ordered after everything else in the boot, so any unit that failed to start has failed by then
  systemd.services.k3s-upgrade-state = {
    description = "Record this node's revision and boot result for the staged upgrades";
    wantedBy = [ "multi-user.target" ];
    after = [ "multi-user.target" "k3s.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe state} boot";
      TimeoutStartSec = "6min";
    };
  };
}
