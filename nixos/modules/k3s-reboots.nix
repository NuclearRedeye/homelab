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
}
