# Docker Service Backups

Checking a host's nightly backups, listing a service's backups, taking one now, keeping one as a named archive until it's deleted, and setting up a new host's backups.

## When to Use

- You want to check last night's backups ran.
- You want to see what backups a service has.
- You need to take a backup now, e.g. before an upgrade.
- You want to create or delete a named backup.
- A host is running Docker services for the first time.

## When Not to Use

- The service runs in the cluster. Use the [k3s service backups](k3s-service-backups.md) runbook instead.
- You want to restore a backup. Use the [Docker service recovery](docker-service-recovery.md) runbook instead.

## Before You Start

- Log in to the host, e.g. `ssh grimlock`. The commands need `sudo`.
- `<service>` is the service's Compose project, e.g. `pihole-trusted`.
- The commands take `--volume` only if a service has more than one backed-up volume.

## Steps

### Check the Nightly Backups

Volumes labelled `homelab.backup: "true"` are backed up nightly, to the NAS at 01:00 UTC and the cloud at 02:00 UTC. Each volume's service is stopped for its backup, one at a time.

1. Check last night's runs using...

   ```sh
   journalctl -u 'docker-volume-backup-*' --since today | grep -E "rclone:|backed up|failed"
   ```

   Expect a `backed up volume` line per volume per target, and no `failed` or `rclone:` lines.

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

### Set Up a New Host's Backups

Each host has its own user at each target, limited to its own folder. `<host>` is the host's name.

1. At the NAS, create a DSM user `<host>` with only the FTP app, **No access** to every share except `Backup`, and `homes` left unticked; **No access** on `homes` breaks key login.
2. Create `Backup/<host>`. Give `<host>` traverse, list and read attributes on `Backup` (this folder only), and everything but change permissions and take ownership on `Backup/<host>`.
3. Create a key with `ssh-keygen -t ed25519 -N '' -f ~/.ssh/<host>-volsync.id_ed25519`, and add its public key to `/var/services/homes/<host>/.ssh/authorized_keys` on the NAS, owned by `<host>`.
4. In the Hetzner Console, create a Storage Box sub-account with base directory `<host>` and only SSH and external reachability on.
5. Create a second key, `~/.ssh/<host>-volsync-cloud.id_ed25519`, and install it using...

   ```sh
   cat ~/.ssh/<host>-volsync-cloud.id_ed25519.pub | ssh -p 23 <sub-account>@<sub-account>.your-storagebox.de install-ssh-key
   ```

6. Keep both keys in Bitwarden. Check each logs in with `sftp`, without a password, and can only see its own folder.
7. If the host isn't on the NAS's network, allow it TCP 22 to the NAS at the router.
8. In the dev shell, add the keys and restic passwords to the host's secrets using...

   ```sh
   F=secrets/<host>.yaml
   sops set $F '["backup_nas_key"]' "$(jq -Rs . < ~/.ssh/<host>-volsync.id_ed25519)"
   sops set $F '["backup_cloud_key"]' "$(jq -Rs . < ~/.ssh/<host>-volsync-cloud.id_ed25519)"
   for t in nas cloud; do sops set $F "[\"restic_${t}_password\"]" "$(openssl rand -base64 32 | jq -R .)"; done
   ```

9. In `nixos/hosts/<host>/default.nix`, import `../../modules/docker-volume-backup.nix` and set `homelab.dockerVolumeBackup.cloudUser` to the sub-account. Deploy.
10. Run `sudo systemctl start docker-volume-backup-nas` and `docker-volume-backup-cloud`, then check them as in [Check the Nightly Backups](#check-the-nightly-backups).

## Verify

- `sudo docker-volume-backup --service <service> --list` shows a backup from the last day at every target, and any archives by name.
- If a command says it's waiting for another backup run, it carries on once that finishes.
