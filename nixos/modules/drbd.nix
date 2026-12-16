{ config, ... }:
{
  # Piraeus's own loader is disabled (#117), so the host provides DRBD 9
  boot.extraModulePackages = [ config.boot.kernelPackages.drbd ];
  boot.kernelModules = [
    "drbd"
    "drbd_transport_tcp"
    "dm_crypt"
    "dm_cache"
    "dm_writecache"
    "loop"
  ];
  boot.extraModprobeConfig = "options drbd usermode_helper=disabled";

  # Points lvm.conf at thin_check, so LVM can activate the pool at boot (#141)
  services.lvm.boot.thin.enable = true;

  # Root isn't on LVM; switch-root kills initrd activation and its marker blocks a retry (#469)
  boot.initrd.services.lvm.enable = false;

  # Discards pass through ext4 and DRBD to the thin pool
  services.fstrim.enable = true;

  # LINSTOR satellite (TLS only, #119) and DRBD replication
  networking.firewall.interfaces.cluster.allowedTCPPortRanges = [
    { from = 3367; to = 3367; }
    { from = 7000; to = 7999; }
  ];
}
