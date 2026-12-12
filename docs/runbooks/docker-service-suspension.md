# Docker Service Suspension

Stopping a host's Docker service and pausing its backups without losing its data, so it can be resumed later.

## When to Use

- You want to stop a service for a while, e.g. one you rarely use, but may want back.
- You want to resume a suspended service.

## When Not to Use

- The service runs in the cluster. Use the [k3s service suspension](k3s-service-suspension.md) runbook instead.
- You want to stop a service briefly, e.g. for maintenance. Run `sudo systemctl stop <service>` on the host, then `sudo systemctl start <service>` when done. Its nightly backups carry on, and a deploy or reboot starts it again.

## Before You Start

- Activate the dev shell. `nix develop`.
- `<service>` is the service's Compose project, which is also its systemd unit, e.g. `pihole-restricted`. `<host>` is the host it runs on, e.g. `grimlock`.
- Only Pi-hole instances can be suspended today, using `instances` in [pihole.nix](../../nixos/modules/pihole.nix). Another service needs the same `suspended` flag in its module first, masking a unit named after its Compose project.
- Suspending a Pi-hole takes it off the network, so check its clients can use another resolver first.
- Suspending keeps the service's volume and every backup. While suspended, nightly runs neither back it up nor forget its old backups, so the last nightly ones stay until you resume.

## Steps

### Suspend

1. Optional: if you might want today's data back, archive it now using the [Docker service backups](docker-service-backups.md#archive-a-backup) runbook. The last nightly backup has everything up to last night.
2. In `nixos/modules/pihole.nix`, set the instance's `suspended` to `true`, e.g...

   ```nix
   restricted = { suspended = true; };
   ```

3. Merge the change to `main`, then deploy it to the host using...

   ```sh
   nixos-rebuild switch \
     --flake .#<host> \
     --build-host <host> \
     --target-host <host> \
     --sudo
   ```

   This masks the service's unit and stops it.

### Resume

1. In `nixos/modules/pihole.nix`, set the instance's `suspended` back to `false`.
2. Merge the change to `main`, then deploy it to the host, as above. This starts the service on its existing volume.
3. If its volume was deleted while it was suspended, the service starts on an empty one. Restore it straight away using the [Docker service recovery](docker-service-recovery.md) runbook, before the next nightly backup at 01:00 UTC.

## Verify

Log in to the host, e.g. `ssh <host>`.

- After suspending:
  - `systemctl is-enabled <service>` prints `masked`.
  - `sudo docker ps --filter label=com.docker.compose.project=<service>` lists nothing.
  - After the next nightly run, `journalctl -u docker-volume-backup-nas --since -1d | grep <service>` shows `skipped volume …, as its service is suspended`.
  - If it instead shows `suspended but may still be in use; backing it up`, its containers are still running. Stop them using `sudo docker stop $(sudo docker ps --quiet --filter label=com.docker.compose.project=<service>)`.
- After resuming:
  - `systemctl is-enabled <service>` prints `enabled`.
  - `sudo docker ps --filter label=com.docker.compose.project=<service>` shows the service `healthy` or `Up`, and its data is as expected.
  - `sudo docker-volume-backup --service <service> --list` shows a new backup at each target after the next nightly run. Its backups still report as paused until then.
