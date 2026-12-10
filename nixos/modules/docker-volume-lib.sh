# Shared by the docker-volume-* commands. The module puts use_target and each
# target's settings before it; see docker-volume-backup.nix.

# One run at a time, however it's started, so two runs never stop the same containers together
# or collide on a repository's exclusive lock
take_lock() {
  exec {lock}>/run/lock/docker-volume-backup
  if ! flock --nonblock "$lock"; then
    echo "waiting for another backup run to finish" >&2
    flock "$lock"
  fi
}

# Asks before going on, and gives up after 5 minutes: the prompt holds the lock, which the
# nightly runs wait on (BAK-003)
confirm() {
  local answer=''
  if ! read -r -t 300 -p "Continue? [y/N] " answer </dev/tty; then
    echo
    echo "Nothing changed (no answer)"
    exit 1
  fi
  case $answer in
    [yY]) ;;
    *) echo "Nothing changed"; exit 1 ;;
  esac
}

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

# Sets volume to the service's backed-up Docker volume, by Compose project and volume.
#   find_volume SERVICE [VOLUME]
find_volume() {
  local service=$1 wanted=${2:-} found compose_name docker_name
  found=$(docker volume ls --filter label=homelab.backup=true --filter "label=com.docker.compose.project=$service" \
    --format '{{.Label "com.docker.compose.volume"}} {{.Name}}')
  if [ -z "$found" ]; then
    echo "$service has no backed-up volumes" >&2
    exit 1
  fi
  if [ -z "$wanted" ]; then
    if [ "$(wc -l <<<"$found")" -gt 1 ]; then
      echo "$service has several backed-up volumes; choose one with --volume: $(cut -d ' ' -f 1 <<<"$found" | paste -s -d ' ')" >&2
      exit 2
    fi
    wanted=${found%% *}
  fi
  volume=''
  while read -r compose_name docker_name; do
    if [ "$compose_name" = "$wanted" ]; then
      volume=$docker_name
    fi
  done <<<"$found"
  if [ -z "$volume" ]; then
    echo "$service has no backed-up volume $wanted" >&2
    exit 1
  fi
}

# jq: a restic snapshot time, to the second in UTC, as the cluster's restore.sh --restore-point takes it
# shellcheck disable=SC2016 # $time is a jq variable, nothing to expand
restore_time='def restore_time: sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | . as $time | try (fromdate | todate) catch $time;'

# Prints the volume's backups and archives at each target, as one table, newest first.
#   list_backups VOLUME TARGET...
list_backups() {
  local volume=$1 target repo json rc
  shift
  for target in "$@"; do
    use_target "$target"
    repo=$(repo_url "$volume")
    rc=0
    json=$(restic --repo "$repo" snapshots --json) || rc=$?
    # restic exits 10 for a new volume, which has no repository until its first backup there
    if [ "$rc" -eq 10 ]; then
      echo "no backups at $target" >&2
      continue
    elif [ "$rc" -ne 0 ]; then
      echo "can't list backups at $target (restic exit $rc)" >&2
      continue
    fi
    jq -r --arg source "$target" "$restore_time"'
        def size: if . == null then "-" elif . >= 1073741824 then "\(. / 1073741824 * 10 | round / 10) GiB"
          else "\(. / 1048576 | round) MiB" end;
        .[]
        | [(.time | restore_time), $source, .short_id, (.summary.total_bytes_processed | size),
           # Only archives have names; they live on host archive.
           (if .hostname == "archive" then .tags // [] | join(",") else "" end)]
        | @tsv' <<<"$json"
  done | sort -r | { printf 'TIME\tSOURCE\tSNAPSHOT\tSIZE\tNAME\n'; cat; } | column -t -s $'\t'
}

# Prints the repository's snapshots archived under NAME as restic's JSON, or [] if it doesn't exist yet.
#   archive_snapshots REPO NAME
archive_snapshots() {
  local json rc=0
  json=$(restic --repo "$1" snapshots --json --host archive --tag "$2") || rc=$?
  if [ "$rc" -eq 10 ]; then
    echo '[]'
  elif [ "$rc" -eq 0 ]; then
    echo "$json"
  else
    echo "can't look up archive $2 in $1 (restic exit $rc)" >&2
    return 1
  fi
}
