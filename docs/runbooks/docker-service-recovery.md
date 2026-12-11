# Docker Service Recovery

Restoring a host's Docker service volume from a backup, replacing everything on it. The end state is the service running on the restored data, with its nightly backups carrying on.

## When to Use

- A service's data has been deleted, damaged or lost, e.g. after a bad upgrade.
- You want to roll a service back to an earlier backup, or to a named archive.
- A host has been replaced under the same name, and its services are running on empty volumes.

## When Not to Use

- The service runs in the cluster. Use the [k3s service recovery](k3s-service-recovery.md) runbook instead.
- You want to take or list backups. Use the [Docker service backups](docker-service-backups.md) runbook instead.
- The backup you need is missing at both targets, or the cloud's are damaged. Use the [cloud backup recovery](cloud-backup-recovery.md) runbook first.

## Before You Start

- Log in to the host, e.g. `ssh grimlock`. The commands run there with `sudo`.
- `<service>` is the service's Compose project, e.g. `pihole-trusted`. It's the part of the volume name before the `_` in `sudo docker volume ls`.
- The command takes `--volume` only if a service has more than one backed-up volume.
- The volume must exist. On a replaced host, deploy it first, which starts its services on empty volumes; the restore then replaces their contents. The host must have the old host's name, as its backups are stored under it.
- The service is down for the whole restore, usually under a minute. Don't run `nixos-rebuild` or reboot the host until it finishes: either can start the service on a part-restored volume.

## Steps

### Choose a Backup

1. List the backups and archives at every target using...

   ```sh
   sudo docker-volume-restore --service <service> --list
   ```

   Pick the `TIME` of the backup to restore, or an archive's `NAME`. Restore from the NAS if it has the backup you want, as it's faster; use `cloud` if it doesn't, or the NAS is down.

2. Optional: if you might want the service's current data back later, archive it first using the [Docker service backups](docker-service-backups.md#archive-a-backup) runbook.

### Restore

This replaces everything on the volume, and stops the service until it finishes.

1. Restore using one of...

   ```sh
   sudo docker-volume-restore --service <service>                               # latest backup at the NAS
   sudo docker-volume-restore --service <service> --restore-point <time>        # newest backup at or before <time>
   sudo docker-volume-restore --service <service> --archive <name>              # a named archive
   ```

   Add `--source cloud` to restore from the cloud instead of the NAS. It shows the exact snapshot it will restore, then asks; with no answer in 5 minutes, it changes nothing.

2. It should end with `Restored <volume> from <source>`, once the service's containers are running again and healthy.

If the restore fails, it stops with the service down, as the volume may be part-restored. Keep it down until it's fixed, so a `nixos-rebuild` or reboot can't start it: stop the stack's systemd unit, e.g. `sudo systemctl stop pihole-trusted` for a Pi-hole. Fix the cause and restore again, then start the unit.

If it says `restored <volume>, but its containers didn't come up healthy`, the data is in place but the service isn't. Check its logs using `sudo docker logs <container>`.

## Verify

- The service is running and healthy, using `sudo docker ps --filter label=com.docker.compose.project=<service>`, whose `STATUS` should say `healthy` or `Up`, and its data is as expected.
- The next nightly backup, at 01:00 UTC to the NAS and 02:00 UTC to the cloud, is of the restored data. Take one now with the [Docker service backups](docker-service-backups.md#take-a-backup-now) runbook if you can't wait.
