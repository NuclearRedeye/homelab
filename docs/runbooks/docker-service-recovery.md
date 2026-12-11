# Docker Service Recovery

Restoring a host's Docker service volume from a backup, replacing everything on it. The end state is the service running on the restored data.

## When to Use

- A service's data has been deleted, damaged or lost, e.g. after a bad upgrade.
- You want to roll a service back to an earlier backup, or to a named archive.
- A replacement host's services are running on empty volumes.

## When Not to Use

- The service runs in the cluster. Use the [k3s service recovery](k3s-service-recovery.md) runbook instead.
- You want to take or list backups. Use the [Docker service backups](docker-service-backups.md) runbook instead.
- The backup you need is missing at both targets. Use the [cloud backup recovery](cloud-backup-recovery.md) runbook first.

## Before You Start

- Log in to the host, e.g. `ssh grimlock`. The commands need `sudo`.
- `<service>` is the service's Compose project, e.g. `pihole-trusted`.
- The service's volume must exist. On a replacement host, deploy first; it must keep the old host's name.
- The service is down for the whole restore. Don't run `nixos-rebuild` or reboot until it finishes, as either can start it mid-restore.

## Steps

### Choose a Backup

1. List the backups and archives at every target using...

   ```sh
   sudo docker-volume-restore --service <service> --list
   ```

   Pick a `TIME` or an archive's `NAME`. Restore from the NAS if it has it, as it's faster.

### Restore

This replaces everything on the volume.

1. Restore using one of...

   ```sh
   sudo docker-volume-restore --service <service>                               # latest backup at the NAS
   sudo docker-volume-restore --service <service> --restore-point <time>        # newest backup at or before <time>
   sudo docker-volume-restore --service <service> --archive <name>              # a named archive
   ```

   Add `--source cloud` to restore from the cloud. It shows the snapshot it will restore, then asks.

2. It should end with `Restored <volume> from <source>`.

If it fails, the service is left down. Stop its systemd unit so nothing starts it, e.g. `sudo systemctl stop pihole-trusted`, fix the cause, restore again, then start the unit.

## Verify

- `sudo docker ps --filter label=com.docker.compose.project=<service>` shows the service `healthy` or `Up`, and its data is as expected.
