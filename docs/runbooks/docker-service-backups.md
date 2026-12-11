# Docker Service Backups

Checking a host's nightly backups of its Docker services, listing a service's backups, taking one now, keeping one as a named archive until it's deleted, and setting up backups on a new host.

## When to Use

- You want to check last night's backups ran.
- You want to see what backups a service has.
- You need to take a backup now, e.g. before some maintenance or an upgrade.
- You want to create a named backup that will persist until it's manually deleted.
- You want to delete a named backup.
- A host is running Docker services for the first time, and needs its backups set up.

## When Not to Use

- The service runs in the cluster. Use the [k3s service backups](k3s-service-backups.md) runbook instead.
- You want to restore a backup. Use the [Docker service recovery](docker-service-recovery.md) runbook instead.
- A host has died and is being replaced under the same name. Its backups carry over; see #381.

## Before You Start

- Log in to the host, e.g. `ssh grimlock`. The commands run there with `sudo`, as only root can read the backup credentials.
- `<service>` is the service's Compose project, e.g. `pihole-trusted`. It's the part of the volume name before the `_` in `sudo docker volume ls`.
- The commands take `--volume` only if a service has more than one backed-up volume.
- Every volume in a compose file has a `homelab.backup` label of `"true"` or `"false"`; only `"true"` volumes are backed up. CI fails without one.

## Steps

### Check the Nightly Backups

Every night each host backs up its `"true"` volumes to the NAS at 01:00 UTC and the cloud at 02:00 UTC, one volume at a time. Each volume's running containers stop until its backup finishes, usually under a minute, so services sharing a role are never down together. Each target keeps 7 daily, 4 weekly and 6 monthly backups, pruned on Sundays.

1. Check last night's runs using...

   ```sh
   journalctl -u 'docker-volume-backup-*' --since today | grep -E "rclone:|backed up|failed"
   ```

   Expect a `backed up volume <volume> to <target>` line for each volume at each target, and no `failed` or `rclone:` lines.

2. If a run is missing, check the timers using `systemctl list-timers 'docker-volume-backup-*'`. A run missed while the host was off starts when it's next up.

### List a Service's Backups

1. List the backups and archives at every target using...

   ```sh
   sudo docker-volume-backup --service <service> --list
   ```

   It prints one table, newest first, with each backup's time, target, snapshot ID, size and, for an archive, its name. Expect a backup from the last day at each target.

2. Optional: check each target's repository is sound using...

   ```sh
   sudo docker-volume-backup --service <service> --check
   ```

   It should print `no errors were found` for each target.

### Take a Backup Now

A manual backup replaces that day's nightly one at each target. If you may need the day's earlier state, archive it instead.

1. Back up to every target using...

   ```sh
   sudo docker-volume-backup --service <service>
   ```

   Add `--target nas` or `--target cloud` for one. It shows what it will stop, then asks; with no answer in 5 minutes, it changes nothing. It stops the service once, backs up to each target, then starts it again.

2. It should end with `Backed up volume <volume> to <targets>`.

### Archive a Backup

An archive is a backup kept until you delete it, under a name of lowercase letters, digits and hyphens, e.g. `before-upgrade`.

1. Take and archive a backup using...

   ```sh
   sudo docker-volume-backup --service <service> --archive <name>
   ```

   It should print `Archived as <name> at <target>` for each target. A name already used at any target makes it stop before backing up. If archiving fails part-way, it says which targets are left; archive those with `--target`.

2. Check it's listed with its name using `sudo docker-volume-backup --service <service> --list`.

### Delete an Archive

This can't be undone at the NAS.

1. Delete it from every target using...

   ```sh
   sudo docker-volume-archive --service <service> --delete <name>
   ```

   It shows the snapshots that will go, then asks. Add `--target` for one target. It should print `Deleted <name> at <target>` for each.

2. Check it's gone using `sudo docker-volume-backup --service <service> --list`.

### Set Up a New Host's Backups

Each host has its own user at the NAS and the Storage Box, limited to its own folder, so one host's credentials can't touch another's backups. `<host>` is the host's name.

1. **NAS user.** In DSM, create a user named `<host>`.
   - In **Applications**, allow **FTP** only, which covers SFTP.
   - In **Permissions**, set **No access** on every share except `Backup`, and leave `homes` unticked. **No access** on `homes` stops key login, as sshd reads the user's keys as that user.
   - Check Control Panel → User → Advanced → User Home is on.

2. **NAS folder.** In File Station, create `Backup/<host>`.
   - On `Backup`, give `<host>` only **Traverse folders**, **List folders** and **Read attributes**, applied to **This folder only**.
   - On `Backup/<host>`, give `<host>` everything except **Change permissions** and **Take ownership**, applied to **This folder, child folders, files**.

3. **NAS key.** Create a key on your machine using `ssh-keygen -t ed25519 -N '' -f ~/.ssh/<host>-volsync.id_ed25519`, and keep a copy in Bitwarden. Log in to the NAS as an admin, and add the public key using...

   ```sh
   H=/var/services/homes/<host>
   sudo mkdir -p $H/.ssh && echo '<public key>' | sudo tee -a $H/.ssh/authorized_keys
   sudo chown -R <host>:users $H/.ssh && sudo chmod 700 $H/.ssh && sudo chmod 600 $H/.ssh/authorized_keys
   ```

4. **Storage Box sub-account.** In the Hetzner Console, open the Storage Box → Sub-accounts → Create, with base directory `<host>`, and only SSH support and external reachability turned on. Note its user, e.g. `u123456-sub3`.

5. **Storage Box key.** Create a second key using `ssh-keygen -t ed25519 -N '' -f ~/.ssh/<host>-volsync-cloud.id_ed25519`, keep a copy in Bitwarden, and install it, giving the sub-account's password when asked, using...

   ```sh
   S=<sub-account user>
   cat ~/.ssh/<host>-volsync-cloud.id_ed25519.pub | ssh -p 23 -o IdentitiesOnly=yes $S@$S.your-storagebox.de install-ssh-key
   ```

6. **Check both.** Each should log in with no password, refuse to list anything outside the host's folder, and allow a `put` then `rm` inside it:

   ```sh
   sftp -i ~/.ssh/<host>-volsync.id_ed25519 -o IdentitiesOnly=yes <host>@192.168.10.10
   sftp -P 23 -i ~/.ssh/<host>-volsync-cloud.id_ed25519 -o IdentitiesOnly=yes $S@$S.your-storagebox.de
   ```

7. **Firewall.** If the host isn't on the NAS's network, add a router rule allowing it TCP 22 to `192.168.10.10`.

8. **Secrets.** From the repo, in the dev shell, add the keys and two new restic passwords to the host's secrets using...

   ```sh
   F=secrets/<host>.yaml
   sops set $F '["backup_nas_key"]' "$(jq -Rs . < ~/.ssh/<host>-volsync.id_ed25519)"
   sops set $F '["backup_cloud_key"]' "$(jq -Rs . < ~/.ssh/<host>-volsync-cloud.id_ed25519)"
   for t in nas cloud; do sops set $F "[\"restic_${t}_password\"]" "$(openssl rand -base64 32 | jq -R .)"; done
   ```

   The restic passwords live only in sops. Without them the backups can't be read, so don't edit them once backups exist.

9. **Config.** In `nixos/hosts/<host>/default.nix`, import `../../modules/docker-volume-backup.nix` and set `homelab.dockerVolumeBackup.cloudUser` to the sub-account's user. Commit, merge, and deploy to the host.

10. **First run.** On the host, run `sudo systemctl start docker-volume-backup-nas`, then the same for `cloud`, and check each as in [Check the Nightly Backups](#check-the-nightly-backups). Each target's repositories are created on the first run.

## Verify

- `sudo docker-volume-backup --service <service> --list` shows a backup from the last day at every target, and any archives by name.
- If a command fails, it prints why. If it says it's waiting for another backup run, a nightly or manual run holds the lock; it carries on once that finishes.
