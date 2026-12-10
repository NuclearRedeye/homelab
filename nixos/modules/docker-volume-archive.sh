# Deletes a Docker volume's archived backup, made by docker-volume-backup --archive.
usage() {
  cat >&2 <<EOF
Usage: docker-volume-archive --service NAME [--volume NAME] [--target TARGET] --delete NAME
  --service  the Compose project, e.g. pihole-trusted
  --volume   the Compose volume the archive is of; defaults to the service's only backed-up one
  --target   where to delete it from, one of $BACKUP_TARGETS; defaults to every target
  --delete   the archive to delete, as docker-volume-backup --list shows it

Asks first, and only ever deletes snapshots on restic host "archive". Their
data is freed at the next Sunday prune.
EOF
  exit 2
}

service='' wanted_volume='' target='' archive=''
while [ $# -gt 0 ]; do
  case $1 in
    --help) usage ;;
  esac
  [ $# -ge 2 ] || { echo "$1 needs a value" >&2; usage; }
  case $1 in
    --service) service=$2 ;;
    --volume) wanted_volume=$2 ;;
    --target) target=$2 ;;
    --delete) archive=$2 ;;
    *) echo "unknown option $1" >&2; usage ;;
  esac
  shift 2
done
[ -n "$service" ] || { echo "--service is required" >&2; usage; }
[ -n "$archive" ] || { echo "--delete is required" >&2; usage; }

if [ -n "$target" ]; then
  use_target "$target"
  targets=("$target")
else
  IFS='|' read -ra targets <<<"$BACKUP_TARGETS"
fi

find_volume "$service" "$wanted_volume"
# restic forget locks a repository outright
take_lock

# Finds the archive at every target first, so the prompt shows everything that will go
declare -A ids
found='' lines=''
for target in "${targets[@]}"; do
  use_target "$target"
  snapshots=$(archive_snapshots "$(repo_url "$volume")" "$archive")
  ids[$target]=$(jq -r '[.[].id] | join(" ")' <<<"$snapshots")
  lines=$(jq -r --arg target "$target" '.[] | [$target, .short_id, .time] | @tsv' <<<"$snapshots")
  [ -z "$lines" ] || found+=$lines$'\n'
done
[ -n "$found" ] || { echo "$volume has no archive named $archive; see docker-volume-backup --list" >&2; exit 1; }

cat <<EOF
Service:  $service
Volume:   $volume
Archive:  $archive

This deletes these snapshots:
$(column -t -s $'\t' <<<"${found%$'\n'}" | sed 's/^/  /')
EOF
confirm

deleted=()
for target in "${targets[@]}"; do
  [ -n "${ids[$target]}" ] || continue
  use_target "$target"
  # By ID, from the host archive lookup above, so nothing else can match
  # shellcheck disable=SC2086 # one word per snapshot ID
  if ! restic --repo "$(repo_url "$volume")" forget ${ids[$target]} >/dev/null; then
    echo "couldn't delete $archive at $target; deleted at: ${deleted[*]:-none}" >&2
    exit 1
  fi
  deleted+=("$target")
  echo "Deleted $archive at $target"
done
