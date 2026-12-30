# Host Upgrades

Checking and steering the nightly upgrades of the NixOS hosts: pausing them, testing a branch on one host and getting a halted rollout going again.

## When to Use

- You want to see where each host's upgrades stand.
- You want a host, a pool or every host to stop upgrading for a while, e.g. while you work on it.
- You want one host to follow a branch before it merges.
- A pool has stopped upgrading because one member's last upgrade hasn't succeeded.

## When Not to Use

- A host is broken after its upgrade. Use the [k3s node rollback](k3s-node-rollback.md) runbook for a k3s node.
- You want to change when hosts upgrade. Edit `system.autoUpgrade.dates` in the host's file instead.

## Before You Start

- Activate the dev shell. `nix develop`.
- Have ssh and sudo on each host, by its name in `nixosConfigurations`.
- Each host upgrades from `main` in its own window (`system.autoUpgrade.dates` in its host file). A host that was off during its window waits for the next one.
- The overrides and the record live in `/var/lib/homelab/upgrade/` on each host, as [ADR 0008](../adr/0008-host-upgrade-state-in-local-files.md) describes. `scripts/upgrades.sh` changes them for you; changes take effect from the host's next run, and a run already going carries on.
- In a pool, no member upgrades while another member's last upgrade is `failed` or `pending`. A member that's paused, or that follows anything other than `main`, is out of the rollout: it neither halts the others nor is held back by them.

## Steps

### Check the Status

1. Show every host's status using `scripts/upgrades.sh status`, or one host's with `--host <host>`.

   - `REVISION`: the commit it runs. `-dirty` means it was deployed by hand from an uncommitted tree.
   - `TARGET`: `main`, or the branch or SHA it follows instead. `invalid` means the target file is malformed, so its runs fail.
   - `PAUSED`: the reason, if paused.
   - `RESULT`: its last upgrade. `pending` means it upgraded and is waiting for a reboot to finish.
   - `REBOOT WAITING`: whether the newest generation needs a boot to take effect.

2. See why a host's last run did or didn't upgrade using `ssh <host> journalctl -u nixos-upgrade -n 30 --no-pager`. A skipped run logs why, e.g. `Skipping upgrade: last upgrade hasn't succeeded on slag is failed`.

### Pause and Resume

1. Pause a host, a pool or every host...

   ```sh
   scripts/upgrades.sh pause --host <host> --reason "<why>"
   scripts/upgrades.sh pause --pool k3s --reason "<why>"
   scripts/upgrades.sh pause --all --reason "<why>"
   ```

   Its windows then pass with no upgrade or reboot. The rest of its pool carry on without it.

2. Resume it with the same selector using `scripts/upgrades.sh resume --host <host>`. It upgrades again from its next window.

### Test a Branch on One Host

1. Push the branch, then point the host at it using `scripts/upgrades.sh target --host <host> --ref <branch>`. A full SHA works too. The host takes it at each window from then on, and the rest of its pool carry on with `main`.
2. To take it now rather than at the next window, run the upgrade using `ssh <host> sudo systemctl start nixos-upgrade`. Outside its reboot window, a k3s node doesn't switch to a change that needs a reboot: its `RESULT` shows `pending` until it reboots.
3. Put it back on `main` using `scripts/upgrades.sh target --host <host> --ref main`. Its next run returns it to `main`.

A deploy by hand from your checkout (`nixos-rebuild switch --target-host <host>`) also works, and holds no one back. The host returns to `main` at its next run.

### Resume a Halted Rollout

The other members' runs log `Skipping upgrade: last upgrade hasn't succeeded on <host> is failed` (or `is pending`). Check that host's status and journal, as above, then:

- **`pending`:** it upgraded and is waiting for its reboot, e.g. it ran outside its reboot window. **For a k3s node, check `kubectl get nodes` shows every other node `Ready` first.** Reboot it using `ssh <host> sudo systemctl reboot`. Once it boots with no failed unit, its `RESULT` becomes `success`; if a unit fails, `failed`.
- **`failed`, with `main` at fault:** merge a fix. The failed host takes it at its next window, as the halt doesn't hold back the host that failed. To take it now, run its upgrade using `ssh <host> sudo systemctl start nixos-upgrade`, and reboot it if its `RESULT` shows `pending`. If the host itself is broken, roll it back first using the [k3s node rollback](k3s-node-rollback.md) runbook.
- **`failed` for a passing reason**, e.g. GitHub or the network was down: run its upgrade again, as above.
- **It can't be fixed soon:** pause it, as above. **The others then take the same revision, so do this only when the failure is particular to that host**, e.g. its hardware.

### A k3s Node Is Down for Good

While a node isn't `Ready`, the others' runs log `Skipping upgrade: not ready or cordoned: <host>`. Pausing doesn't help, as that check covers every node. Remove it using Replace a Failed Node in the [k3s etcd recovery](k3s-etcd-recovery.md) runbook; once it's gone, the others carry on.

## Verify

- `scripts/upgrades.sh status` shows each host as you left it, and exits 0.
- At the next window, each host that isn't paused logs `Cluster can spare this node; upgrading` or `Not in a pool; upgrading`, then `Recorded success` (`journalctl -u nixos-upgrade` on it).
- A paused host's journal shows its window passed with `unmet condition` and no upgrade.
