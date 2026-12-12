# VolumeBackupOverdue

## Meaning

A volume's last successful backup to a target is over 26 hours old, or it has none and its backups were set up over 26 hours ago. Either way at least one nightly backup has failed or not run. The alert's `service`, `volume` and `target` labels say which. `job` says where it runs: `node-exporter` for a host's Docker service, with `instance` naming the host, or `kube-state-metrics` for a cluster service. It resolves once a backup to that target succeeds. Rule: [VolumeBackupOverdue.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/VolumeBackupOverdue.yaml).

## Impact

Nothing is down, but the newest backup at that target is getting older, so a restore from it would lose more. The other target may still be current. If every volume at a target is overdue, the target itself is likely unreachable.

## Diagnosis

Take `<service>`, `<volume>`, `<target>` and, for a host, `<host>` from the alert.

If it has never backed up to that target, the alert counts from when its backups were set up, so the time may be long. It shows as an empty `LAST SYNC` in the cluster, or no `backed up volume` line in the host's journal. The steps below still find the cause.

### On a Host

Log in to the host, e.g. `ssh <host>`.

1. Read the last runs using...

   ```sh
   journalctl -u docker-volume-backup-<target> --since -2d | grep -E "volumes to|backed up|failed|rclone:"
   ```

   - `failed to back up volume …` after an `rclone:` or `Fatal:` line: the target or its credentials. Check the target is up and reachable from the host.
   - `failed to start the containers of volume …`: the backup ran, so this isn't why the alert fired; see the service's own state.
   - No lines at all: the run didn't happen. Go to step 2.

2. Check the timers fired using `systemctl list-timers 'docker-volume-backup-*'`. `LAST` should be within the last day. If the host was off, `Persistent` catches up at boot.

### In the Cluster

Activate the dev shell first. `nix develop`.

1. See the backup's state using...

   ```sh
   kubectl -n <service> get replicationsource -L homelab/backup-target
   kubectl -n <service> describe replicationsource <volume>-<target>
   ```

   `LAST SYNC` is the last success. Under `Conditions`, `Synchronizing` with a reason other than `WaitingForSchedule` means a run is stuck or retrying.

2. Read the mover's logs using `kubectl -n <service> logs job/volsync-src-<volume>-<target>`. restic's last lines usually name the cause: a lock, an unreachable target or a wrong password.

## Mitigation

1. Fix the cause found above. If it's the target, fix that first; every overdue volume there recovers once it's back.

2. Back up now rather than waiting for the night:

   - **Host:** `sudo docker-volume-backup --service <service> --target <target>`, as the [Docker service backups](../docker-service-backups.md) runbook describes.
   - **Cluster:** `scripts/backup.sh --service <service> --target <target>`, as the [k3s service backups](../k3s-service-backups.md) runbook describes.

3. Check it's fixed: the backup ends without errors, and the alert resolves within a few minutes, once the new time is scraped.
