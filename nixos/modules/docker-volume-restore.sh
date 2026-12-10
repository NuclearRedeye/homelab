# Restores a Docker volume from its backups, replacing its contents (BAK-009).
usage() {
  cat >&2 <<EOF
Usage: docker-volume-restore --service NAME [--volume NAME] [--source TARGET] [--restore-point TIME | --archive NAME]
       docker-volume-restore --service NAME [--volume NAME] [--source TARGET] --list
  --service        the Compose project, e.g. pihole-trusted
  --volume         the Compose volume; defaults to the service's only backed-up one
  --source         where to restore from, one of $BACKUP_TARGETS; defaults to the first, or every one with --list
  --restore-point  RFC 3339 time, e.g. 2026-11-22T16:00:00Z; defaults to the latest backup
  --archive        restores the backup archived under NAME by docker-volume-backup --archive
  --list           lists the backups and archives to choose from, changing nothing

The volume must already exist, so on a new host deploy the service first.
Backups are stored under the host's name, so a replacement host must take the old one's.
Asks first, stops the volume's running containers, restores the newest backup
at or before the restore point, then starts them again. On a failure it stops
with them still down.
EOF
  exit 2
}

service='' wanted_volume='' source='' restore_point='' archive='' list=false
while [ $# -gt 0 ]; do
  case $1 in
    --help) usage ;;
    --list) list=true; shift; continue ;;
  esac
  [ $# -ge 2 ] || { echo "$1 needs a value" >&2; usage; }
  case $1 in
    --service) service=$2 ;;
    --volume) wanted_volume=$2 ;;
    --source) source=$2 ;;
    --restore-point) restore_point=$2 ;;
    --archive) archive=$2 ;;
    *) echo "unknown option $1" >&2; usage ;;
  esac
  shift 2
done
[ -n "$service" ] || { echo "--service is required" >&2; usage; }
if [ -n "$restore_point" ] && [[ ! $restore_point =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}(Z|[+-][0-9]{2}:[0-9]{2})$ ]]; then
  echo "--restore-point must be RFC 3339, such as 2026-11-22T16:00:00Z" >&2
  exit 2
fi
if [ -n "$restore_point" ] && [ -n "$archive" ]; then
  echo "choose --restore-point or --archive, not both" >&2
  exit 2
fi
if $list && { [ -n "$restore_point" ] || [ -n "$archive" ]; }; then
  echo "--list changes nothing, so it can't take --restore-point or --archive" >&2
  exit 2
fi

IFS='|' read -ra targets <<<"$BACKUP_TARGETS"
if [ -n "$source" ]; then
  use_target "$source"
  targets=("$source")
fi

find_volume "$service" "$wanted_volume"
# Held until the end, so no backup runs while the volume is part-restored
take_lock

if $list; then
  list_backups "$volume" "${targets[@]}"
  exit 0
fi

source=${targets[0]}
use_target "$source"
repo=$(repo_url "$volume")
if [ -n "$archive" ]; then
  snapshot=$(archive_snapshots "$repo" "$archive" | jq -c '.[0] // empty')
  [ -n "$snapshot" ] || { echo "$volume has no archive named $archive at $source; see --list" >&2; exit 1; }
else
  # Archives count too: each is a backup of the volume at its time.
  # Times are UTC on these hosts; any other offset makes fromdate fail, not pick the wrong one.
  before=$(date -u -d "${restore_point:-now}" +%s)
  snapshot=$(restic --repo "$repo" snapshots --json \
    | jq -c --argjson before "$before" "$restore_time"'
      map(select((.time | restore_time | fromdate) <= $before)) | max_by(.time | restore_time | fromdate) // empty')
  [ -n "$snapshot" ] || { echo "$volume has no backup at $source${restore_point:+ at or before $restore_point}; see --list" >&2; exit 1; }
fi
snapshot_id=$(jq -r .id <<<"$snapshot")
# The volume's path when it was backed up, which a new host's Docker may not match
snapshot_path=$(jq -r '.paths[0]' <<<"$snapshot")
mountpoint=$(docker volume inspect --format '{{.Mountpoint}}' "$volume")
running=$(docker ps --format '{{.Names}}' --filter "volume=$volume")
wanted=${restore_point:-latest backup}
if [ -n "$archive" ]; then
  wanted="archive $archive"
fi

cat <<EOF
Service:        $service
Volume:         $volume
Source:         $source
Restore point:  $wanted
Snapshot:       $(jq -r "$restore_time"'"\(.short_id), taken \(.time | restore_time)"' <<<"$snapshot")

This ${running:+stops $(paste -s -d ' ' <<<"$running") and }replaces everything on $volume with that backup.
Don't run nixos-rebuild or reboot until it finishes: either can start the service mid-restore.
EOF
confirm

stop_containers "$volume"
# Left down on a failure, as the volume may be part-restored
down=("${stopped[@]}")
stopped=()
# A systemd unit that runs the stack would start it again on a nixos-rebuild or reboot
trap 'echo "restore failed, so $volume may be part-restored and its containers are left down.
Keep them down with the stack'"'"'s systemd unit (for a Pi-hole, systemctl stop pihole-<name>), then restore again." >&2' EXIT

echo "Restoring $volume from $source"
# --delete removes files the backup doesn't have, so the volume ends up exactly as backed up
restic --repo "$repo" restore "$snapshot_id:$snapshot_path" --target "$mountpoint" --delete

# The data is in place, so from here an interruption starts them again
stopped=("${down[@]}")
trap start_stopped EXIT
if ! start_containers; then
  echo "restored $volume, but its containers didn't come up healthy" >&2
  exit 1
fi
echo "Restored $volume from $source"
