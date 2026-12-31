# NodeFilesystemAlmostOutOfSpace

## Meaning

A host's own filesystem has had under 15% free (warning) or under 10% free (critical) for 5 minutes. The alert's `instance` and `mountpoint` labels say which host and filesystem; cluster nodes also carry `node`. In-memory filesystems (`tmpfs`, `ramfs`) and `/nix/store`, a bind mount of `/`, are skipped. A critical mutes the warning for the same filesystem only. Rule: [NodeFilesystemAlmostOutOfSpace.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/NodeFilesystemAlmostOutOfSpace.yaml).

## Impact

Nothing is down yet. On cluster nodes, k3s keeps its images on `/`: kubelet starts deleting unused images at 15% free, about when the warning fires, and evicts pods at 5% free, below the critical's line. Once `/` is full, services on the host fail their writes and NixOS upgrades fail to build. Once `/boot` is full, a new generation can't be installed, so upgrades stop. At under 10% free that can be hours away.

## Diagnosis

Take `<instance>` and `<mountpoint>` from the alert's labels. Log in to the host, e.g. `ssh <instance>`.

1. See how full it is and how fast it's filling. In Grafana, open the **NixOS Hosts** dashboard from the alert's dashboard link. A steady climb means normal growth; a sudden jump means something new is writing.

2. Find what takes the space using...

   ```sh
   df -h <mountpoint>
   sudo du -xh -d 1 <mountpoint> | sort -h | tail
   ```

   `-x` stays on the one filesystem. Repeat `du` on the biggest directory until the cause stands out.

3. For `/`, check the usual suspects using...

   ```sh
   sudo du -sh /nix/store /var/log /var/lib/rancher /var/lib/docker 2>/dev/null
   sudo journalctl --disk-usage
   ```

   `/var/lib/rancher` is k3s's images on cluster nodes; `/var/lib/docker` is Docker's on Docker hosts. Nix collects garbage weekly, and during a build when under 5 GiB is free, so a big `/nix/store` is usually a build in progress or old generations still kept. journald is capped at 1 GiB, so a bigger `/var/log` is something writing its own files.

4. For `/boot`, list what's installed using...

   ```sh
   ls -lh /boot/EFI/nixos
   sudo nix-env -p /nix/var/nix/profiles/system --list-generations
   ```

   Hosts keep 10 boot entries (`boot.loader.systemd-boot.configurationLimit`). Each holds a kernel and initrd, so a much bigger kernel or initrd can fill it.

## Mitigation

1. **Old Nix generations or store paths:** delete all but the newest 3 system generations, then their store paths. **Deleted generations can't be rolled back to; `+3` keeps the current one and two before it for [k3s node rollback](../k3s-node-rollback.md).**

   ```sh
   sudo nix-env -p /nix/var/nix/profiles/system --delete-generations +3
   sudo nix-collect-garbage
   ```

   The second command ends by printing how much it freed; 0 means the space is elsewhere.

2. **`/boot` full:** after garbage collection, rewrite the boot entries so the deleted generations' kernels go, using...

   ```sh
   sudo /run/current-system/bin/switch-to-configuration boot
   ```

   If it still fills, lower `configurationLimit` in `nixos/hosts/<instance>/default.nix`, commit and push.

3. **Unused container images:** on a cluster node, `sudo k3s crictl rmi --prune`; on a Docker host, `docker image prune -a`. Both only remove images no container uses.

4. **Something new is writing:** stop it first, such as a debug log level or a runaway service, then clean up. Logs over journald's cap point at a service logging too much rather than the cap being too low.

5. Check it's fixed: the filesystem has over 15% free, and the alert resolves within a few minutes.
