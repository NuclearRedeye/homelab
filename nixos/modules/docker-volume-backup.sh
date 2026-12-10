# Backs up every Docker volume labelled homelab.backup=true to one target.
# Usage: docker-volume-backup <target>
# Expects BACKUP_HOST, BACKUP_REPO_PREFIX, RESTIC_PASSWORD_FILE and the rclone
# remote's RCLONE_CONFIG_* settings in the environment; see docker-volume-backup.nix.
# See docs/requirements/backups.md for the schedule (BAK-003) and retention (BAK-004).

target=$1

# Containers this run stopped, so they're started again however it exits
stopped=()

start_stopped() {
  if [ ${#stopped[@]} -gt 0 ]; then
    docker start "${stopped[@]}" >/dev/null || true
  fi
}
trap start_stopped EXIT
# Turn systemd's stop into a normal exit, so the trap above still runs
trap 'exit 143' TERM INT

# Waits until each container is healthy, or running if it has no health check
wait_until_up() {
  local id status
  for id in "$@"; do
    for _ in $(seq 60); do
      status=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id")
      case $status in
        healthy | running) continue 2 ;;
      esac
      sleep 5
    done
    echo "container $id is still $status after 5 minutes" >&2
    return 1
  done
}

# <compose project>/<compose volume>, or the volume's own name outside Compose
repo_path() {
  local project volume
  project=$(docker volume inspect --format '{{index .Labels "com.docker.compose.project"}}' "$1")
  volume=$(docker volume inspect --format '{{index .Labels "com.docker.compose.volume"}}' "$1")
  if [ -n "$project" ] && [ -n "$volume" ]; then
    echo "$project/$volume"
  else
    echo "$1"
  fi
}

backup_volume() {
  local name=$1 mountpoint err rc=0
  mountpoint=$(docker volume inspect --format '{{.Mountpoint}}' "$name") || return 1
  RESTIC_REPOSITORY="$BACKUP_REPO_PREFIX$(repo_path "$name")" || return 1
  export RESTIC_REPOSITORY

  # restic exits 10 when the repository doesn't exist yet; show any other error
  err=$(restic cat config 2>&1 >/dev/null) || rc=$?
  if [ "$rc" -eq 10 ]; then
    restic init || return 1
  elif [ "$rc" -ne 0 ]; then
    echo "$err" >&2
    echo "can't open $RESTIC_REPOSITORY (restic exit $rc)" >&2
    return 1
  fi

  # Only running containers, so a service stopped on purpose stays stopped (BAK-004)
  mapfile -t stopped < <(docker ps --quiet --filter "volume=$name")
  if [ ${#stopped[@]} -gt 0 ]; then
    if ! docker stop "${stopped[@]}" >/dev/null; then
      start_stopped
      stopped=()
      return 1
    fi
  fi

  rc=0
  restic backup --host "$BACKUP_HOST" "$mountpoint" || rc=$?

  # Start them before moving on, so services sharing a role are never down together
  if [ ${#stopped[@]} -gt 0 ]; then
    docker start "${stopped[@]}" >/dev/null || rc=1
    wait_until_up "${stopped[@]}" || rc=1
    stopped=()
  fi
  [ "$rc" -eq 0 ] || return 1

  # Archives are rehosted, so forgetting by this host leaves them alone.
  # Prune weekly, like VolSync; it's slow on the NAS.
  local prune=()
  if [ "$(date -u +%u)" -eq 7 ]; then
    prune=(--prune)
  fi
  restic forget --host "$BACKUP_HOST" --keep-daily 7 --keep-weekly 4 --keep-monthly 6 "${prune[@]}"
}

# TODO(#167): Report each result the way the cluster's backups do; for now it's journal lines and the unit's exit status
volumes=$(docker volume ls --quiet --filter label=homelab.backup=true)
failed=0
for name in $volumes; do
  if backup_volume "$name"; then
    echo "backed up volume $name to $target"
  else
    echo "failed to back up volume $name to $target" >&2
    failed=1
  fi
done

exit "$failed"
