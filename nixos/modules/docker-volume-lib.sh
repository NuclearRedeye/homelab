# Shared by the docker-volume-* commands. The module puts use_target and each
# target's settings before it; see docker-volume-backup.nix.

# One run at a time, however it's started, so two runs never stop the same containers together
exec {lock}>/run/lock/docker-volume-backup
flock "$lock"

# Containers this run stopped, so they're started again however it exits
stopped=()

start_stopped() {
  if [ ${#stopped[@]} -gt 0 ]; then
    docker start "${stopped[@]}" >/dev/null || true
  fi
}
trap start_stopped EXIT
# Turn systemd's stop into a normal exit, so the trap above still runs
trap 'exit 143' TERM
trap 'exit 130' INT

# Only running containers, so a service stopped on purpose stays stopped (BAK-004)
stop_containers() {
  local ids
  # Not a process substitution, which would hide a failing docker ps
  ids=$(docker ps --quiet --filter "volume=$1") || return 1
  stopped=()
  if [ -n "$ids" ]; then
    mapfile -t stopped <<<"$ids"
  fi
  if [ ${#stopped[@]} -gt 0 ] && ! docker stop "${stopped[@]}" >/dev/null; then
    start_stopped
    stopped=()
    return 1
  fi
}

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

start_containers() {
  local rc=0
  if [ ${#stopped[@]} -gt 0 ]; then
    docker start "${stopped[@]}" >/dev/null || rc=1
    wait_until_up "${stopped[@]}" || rc=1
    stopped=()
  fi
  return "$rc"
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

# The volume's repository at the current target
repo_url() {
  local path
  path=$(repo_path "$1") || return 1
  echo "$BACKUP_REPO_PREFIX$path"
}

# Checks a repository can be opened, creating it if needed
open_repo() {
  local err rc=0

  # restic exits 10 when the repository doesn't exist yet; show any other error
  err=$(restic --repo "$1" cat config 2>&1 >/dev/null) || rc=$?
  if [ "$rc" -eq 10 ]; then
    restic --repo "$1" init || return 1
  elif [ "$rc" -ne 0 ]; then
    echo "$err" >&2
    echo "can't open $1 (restic exit $rc)" >&2
    return 1
  fi
}
