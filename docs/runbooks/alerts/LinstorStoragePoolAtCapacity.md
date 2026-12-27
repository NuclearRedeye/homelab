# LinstorStoragePoolAtCapacity

## Meaning

A node's LINSTOR thin pool has been over 80% full for 15 minutes. The pool holds that node's copy of every replicated volume, and takes its whole disk. The alert's `node` and `storage_pool` labels say which. Every node holds a copy of every volume, so the others are usually close behind. Rule: [LinstorStoragePoolAtCapacity.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/LinstorStoragePoolAtCapacity.yaml).

## Impact

Nothing is down yet. Once the pool is full, every write to every volume on it fails, which can corrupt the databases on them. Failover won't help, as the other nodes' pools hold the same data. The pool can't grow, so the only way out is freeing space.

## Diagnosis

Activate the dev shell first. `nix develop`. Define the `lin` helper from the [replicated storage](../replicated-storage.md#before-you-start) runbook.

1. See each pool's space using `lin storage-pool list`. `FreeCapacity` of `TotalCapacity` on the `thin` pool is what the alert reads.

   - **One node at 0 KiB free, the others not:** its pool isn't active, not full; usually just after that node booted. `lin resource list` shows its replicas `Unknown`. On the node, `sudo lvs -a linstor_thin` shows the pool without `a` in its attributes, and `journalctl -b | grep -i "check of pool"` may show the boot's pool check was interrupted. #471 fixed the known cause (#469); if it comes back, rebooting that node clears it.
   - **One node far fuller than the others:** a replica there may hold stale data; check it as the replicated storage runbook's [Check a Volume](../replicated-storage.md#check-a-volume) describes.

2. Find which volumes take the space using `lin volume list -s thin`. `Allocated` is what each volume takes from that node's pool, against its cap in `lin volume-definition list`.

3. Compare a big volume's `Allocated` with what its filesystem holds. In Grafana's Explore, run `kubelet_volume_stats_used_bytes` and find the claim whose volume (`kubectl get pv <resource>`) matches. Allocated well above used means deleted files haven't been trimmed yet.

4. Look for volumes no claim uses: a resource in `lin resource-definition list` with no PV of the same name in `kubectl get pv`.

## Mitigation

1. **Untrimmed space:** trim now rather than waiting for the weekly `fstrim.timer`. Discards pass through DRBD, so every replica gets the space back.

   1. Find the node running the volume's pod using `kubectl -n <namespace> get pod -o wide`.
   2. ssh to that node and run `sudo fstrim -av`.

2. **Leftover volumes:** **this deletes data; check the volume isn't needed and has a backup first.** Delete it with `lin resource-definition delete <resource>`.

3. **A service holding too much:** remove old data through the service itself, then trim as in step 1. Claims can't shrink; moving a service to a smaller one means restoring it into a new claim, as the [k3s service recovery](../k3s-service-recovery.md) runbook describes.

4. **Simply full:** the caps add up to the pool. Free space as above, or plan bigger disks.

5. Check it's fixed: `lin storage-pool list` shows the `thin` pool under 80% used on every node, and the alert resolves within a few minutes.
