# Backs up every Docker volume labelled homelab.backup=true to one target.
# Usage: docker-volume-backup --all --target <target>, with targets set in docker-volume-backup.nix
# See docs/requirements/backups.md for the schedule (BAK-003) and retention (BAK-004).

usage() {
  echo "usage: docker-volume-backup --all --target $BACKUP_TARGETS" >&2
  exit 2
}

all=false target=''
while [ $# -gt 0 ]; do
  case $1 in
    --all) all=true; shift ;;
    --target)
      [ $# -ge 2 ] || usage
      target=$2
      shift 2
      ;;
    *) echo "unknown option $1" >&2; usage ;;
  esac
done
# TODO(#363): Back up one service's volume, as the cluster's backup.sh --service does
if ! $all || [ -z "$target" ]; then
  usage
fi
use_target "$target"

backup_volume() {
  local name=$1 mountpoint repo rc=0
  mountpoint=$(docker volume inspect --format '{{.Mountpoint}}' "$name") || return 1
  repo=$(repo_url "$name") || return 1
  open_repo "$repo" || return 1
  stop_containers "$name" || return 1

  restic --repo "$repo" backup --host "$BACKUP_HOST" "$mountpoint" || rc=$?

  # Start them before moving on, so services sharing a role are never down together
  start_containers || rc=1
  [ "$rc" -eq 0 ]
}

# Archives are rehosted, so forgetting by this host leaves them alone.
# Prune weekly, like VolSync; it's slow on the NAS.
forget_old() {
  local repo prune=()
  repo=$(repo_url "$1") || return 1
  if [ "$(date -u +%u)" -eq 7 ]; then
    prune=(--prune)
  fi
  restic --repo "$repo" forget --host "$BACKUP_HOST" --keep-daily 7 --keep-weekly 4 --keep-monthly 6 "${prune[@]}"
}

# TODO(#167): Report each result the way the cluster's backups do; for now it's journal lines and the unit's exit status
volumes=$(docker volume ls --quiet --filter label=homelab.backup=true)
failed=0
for name in $volumes; do
  if ! backup_volume "$name"; then
    echo "failed to back up volume $name to $target" >&2
    failed=1
  elif ! forget_old "$name"; then
    echo "backed up volume $name to $target, but failed to forget old snapshots" >&2
    failed=1
  else
    echo "backed up volume $name to $target"
  fi
done

exit "$failed"
