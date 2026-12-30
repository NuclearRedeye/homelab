{ config, lib, pkgs, ... }:
let
  gate = pkgs.writeShellApplication {
    name = "k3s-reboots-gate";
    runtimeInputs = [ config.services.k3s.package pkgs.drbd pkgs.jq ];
    runtimeEnv.NODE_NAME = config.networking.hostName;
    text = builtins.readFile ./k3s-reboots.sh;
  };
in
{
  # Reboots only when the kernel, initrd or modules changed; otherwise it switches live
  system.autoUpgrade = {
    allowReboot = true;

    # Covers the 05:00 runs, their 15-minute delay and the build; 04:59 as nixpkgs
    # compares strictly. Outside it, a run neither reboots nor switches: the new
    # generation waits as the boot default, so a catch-up run at boot can't reboot at an odd hour.
    rebootWindow = {
      lower = "04:59";
      upper = "06:30";
    };
  };

  # Skips the run, rather than failing it, while the cluster can't spare this node.
  # Fails closed: if the API or drbdsetup can't answer, the unit fails and the node doesn't upgrade.
  systemd.services.nixos-upgrade.serviceConfig.ExecCondition = [ (lib.getExe gate) ];
}
