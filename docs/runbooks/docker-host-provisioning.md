# Docker Host Provisioning

Setting up a NixOS host to run Docker services. The end state is the host backing up its services' volumes nightly to the NAS and the cloud.

## When to Use

- A host is running Docker services for the first time.

## When Not to Use

- The host is a cluster node. Follow First Install in the [README](../../README.md) instead.
- A host has died and is being replaced under the same name. It keeps its backup users and secrets; see #381.

## Before You Start

- Install the host using First Install in the [README](../../README.md), so it can decrypt its secrets.
- Activate the dev shell. `nix develop`.
- You need admin access to the NAS's DSM, the Hetzner Console and the router.
- `<host>` is the host's name.

## Steps

### Telemetry

The backup module brings in node-exporter, which reports each volume's last successful backup and when its backups were set up.

1. Issue the host's node-exporter certificate into its secrets using `scripts/telemetry-cert.sh host <host>`.
2. Add `<host>.${LAN_DOMAIN}:9100` to the targets in `kubernetes/apps/victoria-metrics/config/node-exporter-scrape.yaml`.

### Backups

Each host has its own user at each target, limited to its own folder.

1. At the NAS, create a DSM user `<host>` with only the FTP app, **No access** to every share except `Backup`, and `homes` left unticked; **No access** on `homes` breaks key login.
2. Create `Backup/<host>`. Give `<host>` traverse, list and read attributes on `Backup` (this folder only), and everything but change permissions and take ownership on `Backup/<host>`.
3. Create a key with `ssh-keygen -t ed25519 -N '' -f ~/.ssh/<host>-volsync.id_ed25519`, and add its public key to `/var/services/homes/<host>/.ssh/authorized_keys` on the NAS, owned by `<host>`.
4. In the Hetzner Console, create a Storage Box sub-account with base directory `<host>` and only SSH and external reachability on.
5. Create a second key, `~/.ssh/<host>-volsync-cloud.id_ed25519`, and install it using...

   ```sh
   cat ~/.ssh/<host>-volsync-cloud.id_ed25519.pub | ssh -p 23 <sub-account>@<sub-account>.your-storagebox.de install-ssh-key
   ```

6. Keep both keys in the password manager. Check each logs in with `sftp`, without a password, and can only see its own folder.
7. If the host isn't on the NAS's network, allow it TCP 22 to the NAS at the router.
8. Add the keys and restic passwords to the host's secrets using...

   ```sh
   F=secrets/<host>.yaml
   sops set $F '["backup_nas_key"]' "$(jq -Rs . < ~/.ssh/<host>-volsync.id_ed25519)"
   sops set $F '["backup_cloud_key"]' "$(jq -Rs . < ~/.ssh/<host>-volsync-cloud.id_ed25519)"
   for t in nas cloud; do sops set $F "[\"restic_${t}_password\"]" "$(openssl rand -base64 32 | jq -R .)"; done
   ```

9. In `nixos/hosts/<host>/default.nix`, import `../../modules/docker-volume-backup.nix` and set `homelab.dockerVolumeBackup.cloudUser` to the sub-account. Deploy.
10. On the host, run `sudo systemctl start docker-volume-backup-nas` and `docker-volume-backup-cloud`.

## Verify

- On the host, `journalctl -u 'docker-volume-backup-*' --since today | grep -E "rclone:|backed up|failed"` shows a `backed up volume` line per volume per target, and no `failed` or `rclone:` lines.
