# k3s Node Rollback

Putting a k3s node back on its previous NixOS generation after a nightly upgrade leaves it broken.

## When to Use

- A node is down or not ready after its nightly upgrade, e.g. `TargetDown` for its node-exporter or `KubeNodeNotReady`, and the new generation is the cause.
- A change you deployed by hand broke a node.

## When Not to Use

- The node broke for another reason, e.g. a full disk or the network. The previous generation has the same problem; follow the alert's runbook instead.
- The node is down because its hardware failed. Use the [k3s etcd recovery](k3s-etcd-recovery.md) runbook.

## Before You Start

- Activate the dev shell. `nix develop`.
- `<node>` is the broken node, e.g. `slag`.
- Each node upgrades on its own days (`system.autoUpgrade.dates` in its host file), and reboots only while every other node is `Ready` and no node is cordoned. Once this node is healthy again, the next node's run applies the same revision, so stop it first: see step 1.
- Each node keeps its last 10 generations in the boot menu. Don't garbage-collect until this is done.

## Steps

1. Pause every node's upgrades by cordoning the broken node. While any node is cordoned, every node's nightly run skips, this one's too...

   ```sh
   kubectl cordon <node>
   ```

2. Check the nightly upgrade caused it. If the node answers over ssh, see what its last run did and which generation it booted...

   ```sh
   ssh <node> "journalctl -u nixos-upgrade -b -1 --no-pager | tail -20"
   ssh <node> nixos-rebuild list-generations
   ```

   The newest generation is `current`. If `/run/booted-system` matches it (`ssh <node> readlink /run/booted-system /nix/var/nix/profiles/system` prints the same path twice), the node is running the new generation. If the log shows no upgrade since the node last worked, the generation isn't the cause: uncordon it and go back to the alert's runbook.

3. Roll back. **Run `--rollback` only once: each run moves back one more generation.**

   - **The node boots and answers over ssh:** **check `kubectl get nodes` shows every other node `Ready` first; this reboots the node, and with two nodes down etcd loses quorum.** Make the previous generation the boot default, then reboot into it...

     ```sh
     nixos-rebuild boot --rollback --target-host <node> --sudo
     ssh <node> sudo systemctl reboot
     ```

     `boot`, not `switch`, so the old system never runs on the new kernel.

   - **The node doesn't boot, or doesn't answer:** at the node, with a keyboard and monitor, power it off and on. In the boot menu, which shows for 5 seconds, pick the entry one below the top, then let it boot. That only lasts until the next reboot, so make it the default once it answers over ssh...

     ```sh
     nixos-rebuild boot --rollback --target-host <node> --sudo
     ```

     No reboot needed, as it's already running that generation.

4. Revert or fix the change on `main`. Once it's merged, uncordon the node to let upgrades resume...

   ```sh
   kubectl uncordon <node>
   ```

   The next nightly runs apply the fix.

## Verify

- `ssh <node> readlink /run/booted-system /nix/var/nix/profiles/system` prints the same path twice, and `ssh <node> nixos-rebuild list-generations` shows the previous generation as `current`.
- `kubectl get nodes` shows `<node>` `Ready`.
- Every replica is `UpToDate` again within an hour, as the [replicated storage](replicated-storage.md#check-a-volume) runbook describes. If one stays short, follow `LinstorReplicaNotUpToDate`.
- After uncordoning, the next node's nightly run logs `Cluster can spare this node; upgrading` (`journalctl -u nixos-upgrade` on it).

If the node still isn't `Ready` on the previous generation, the generation wasn't the cause. Leave it cordoned, so upgrades stay paused, and follow the alert's runbook.
