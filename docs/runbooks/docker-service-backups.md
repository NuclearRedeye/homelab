# Docker Service Backups

Listing a host's Docker service's backups, taking one now, and keeping one as a named archive until it's deleted.

## When to Use

- You want to see what backups a service has.
- You need to take a backup now, e.g. before an upgrade.
- You want to create or delete a named backup.

## When Not to Use

- The service runs in the cluster. Use the [k3s service backups](k3s-service-backups.md) runbook instead.
- You want to restore a backup. Use the [Docker service recovery](docker-service-recovery.md) runbook instead.
- You want to stop a service and pause its backups for a while. Use the [Docker service suspension](docker-service-suspension.md) runbook instead.
- A host is running Docker services for the first time. Use the [Docker host provisioning](docker-host-provisioning.md) runbook to set up its backups.

## Before You Start

- Log in to the host, e.g. `ssh grimlock`. The commands need `sudo`.
- `<service>` is the service's Compose project, e.g. `pihole-trusted`.
- The commands take `--volume` only if a service has more than one backed-up volume.

## Steps

### List a Service's Backups

1. List the backups and archives at every target using...

   ```sh
   sudo docker-volume-backup --service <service> --list
   ```

   Expect a backup from the last day at each target.

2. Optional: check each target's repository using `sudo docker-volume-backup --service <service> --check`. It should print `no errors were found` for each.

### Take a Backup Now

A manual backup replaces that day's nightly one at each target. If you may need the day's earlier state, archive it instead.

1. Back up to every target using...

   ```sh
   sudo docker-volume-backup --service <service>
   ```

   Add `--target nas` or `--target cloud` for one. It asks before stopping the service.

2. It should end with `Backed up volume <volume> to <targets>`.

### Archive a Backup

An archive is a backup kept until you delete it, under a name of lowercase letters, digits and hyphens, e.g. `before-upgrade`.

1. Take and archive a backup using...

   ```sh
   sudo docker-volume-backup --service <service> --archive <name>
   ```

   It should print `Archived as <name> at <target>` for each target.

### Delete an Archive

This can't be undone at the NAS.

1. Delete it from every target using...

   ```sh
   sudo docker-volume-archive --service <service> --delete <name>
   ```

   It shows what will go, then asks. It should print `Deleted <name> at <target>` for each.

## Verify

- `sudo docker-volume-backup --service <service> --list` shows a backup from the last day at every target, and any archives by name.
- If a command says it's waiting for another backup run, it carries on once that finishes.
