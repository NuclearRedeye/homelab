# LinstorReplicaNotUpToDate

## Meaning

One replica of a LINSTOR volume hasn't been `UpToDate` for an hour. The alert's `resource` and `node` labels say which volume and which node's copy. A node's resync after a reboot takes minutes, and even a full resync of the largest volume takes under an hour, so a replica still short after that has usually stalled. If the node itself is down, its `TargetDown` alert mutes this one. Rule: [LinstorReplicaNotUpToDate.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/LinstorReplicaNotUpToDate.yaml).

## Impact

Nothing is down. The volume keeps working on its other copies, but it has one fewer good copy than it should, so one more failure could leave it on one copy or none. A backup that clones the volume may also wait on it, so `VolumeBackupOverdue` can follow.

## Diagnosis

Activate the dev shell first. `nix develop`. Define the `lin` and `drbd` helpers from the [replicated storage](../replicated-storage.md#before-you-start) runbook, and set `R` to the alert's `resource`.

1. See the replica's state using `lin resource list -r $R`, and read it as the replicated storage runbook's [Check a Volume](../replicated-storage.md#check-a-volume) describes.

   - **`Unknown`:** LINSTOR can't reach that node's satellite. Check `lin node list` and the satellite pod on that node.
   - **`Diskless` on a node that should hold a copy, or `Diskless(Detached)`:** the replica lost its disk, usually after an I/O error. On the node, check the thin pool is active using `sudo lvs linstor_thin` (`a` in the pool's attributes) and look for disk errors using `journalctl -k | grep -iE "I/O error|drbd"`. Go to Mitigation step 3.
   - **`Outdated`, or `StandAlone` in `drbd <node> drbdsetup status $R`:** the replica isn't connected to the others. Go to Mitigation step 2.
   - **`SyncTarget(n%)` or `Inconsistent`:** it's resyncing. Go to step 2.

2. Check whether the resync is moving, using `drbd <node> drbdsetup status $R --verbose --statistics` twice, a minute apart, against the alert's node.

   - **`done` rising:** it's slow, not stalled. Writes from the app slow it down; leave it to finish.
   - **`done` and `out-of-sync` unchanged, `dbdt1` near 0, and `unacked` above 0:** it has stalled. It's usually syncing from two peers at once, one as `SyncTarget` and the other as `PausedSyncT` with `resync-suspended:dependency`. That's a known DRBD bug (#472). Go to Mitigation.

## Mitigation

1. **A stalled resync from two peers:** on the alert's node, disconnect the peer that's `PausedSyncT`, and leave it disconnected until the replica is `UpToDate`...

   ```sh
   drbd <node> drbdadm disconnect $R:<paused-peer>
   drbd <node> drbdsetup status $R    # repeat until disk:UpToDate
   drbd <node> drbdadm connect $R:<paused-peer>
   ```

   Don't disconnect and reconnect at once: it goes straight back into the same stall. Reconnecting after `UpToDate` needs little or no resync. If the replica still doesn't move with the paused peer disconnected, reconnect it and try the same with the other peer instead.

2. **A disconnected replica:** reconnect it using `drbd <node> drbdadm connect $R`. It should go `Connected`, then resync to `UpToDate`. If it drops back to `StandAlone`, it's in split-brain (`journalctl -k | grep -i split-brain` on the node); don't try to merge the copies, go to step 3.

3. **A replica that lost its disk or won't recover:** **this discards that node's copy; check the other replicas are `UpToDate` first.** Rebuild it from the good copies, as the replicated storage runbook's [Rebuild a Replica](../replicated-storage.md#rebuild-a-replica) describes.

4. Check it's fixed: `lin resource list -r $R` shows `UpToDate` on every node, and the alert resolves within a few minutes.
