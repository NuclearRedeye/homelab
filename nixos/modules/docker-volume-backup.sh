# Backs up Docker volumes labelled homelab.backup=true; see docs/requirements/backups.md.
usage() {
  cat >&2 <<EOF
Usage: docker-volume-backup --service NAME [--volume NAME] [--target TARGET] [--archive NAME]
       docker-volume-backup --service NAME [--volume NAME] [--target TARGET] --list | --check
       docker-volume-backup --all [--target TARGET]
  --service  the Compose project, e.g. pihole-trusted
  --volume   the Compose volume; defaults to the service's only backed-up one
  --target   where to back up to, one of $BACKUP_TARGETS; defaults to every target in that order
  --archive  keeps the backup until deleted by docker-volume-archive, under NAME (lowercase letters, digits and hyphens)
  --list     lists the backups and archives at each target, changing nothing
  --check    checks each target's repository structure, changing nothing; not every file's data
  --all      backs up every backed-up volume, then applies retention (BAK-004); the nightly runs use it

A backup stops the volume's running containers until it finishes, as the nightly ones do.
An archived backup moves to restic host "archive", which the nightly retention never forgets.
EOF
  exit 2
}

service='' wanted_volume='' target='' archive='' list=false check=false all=false
while [ $# -gt 0 ]; do
  case $1 in
    --help) usage ;;
    --list) list=true; shift; continue ;;
    --check) check=true; shift; continue ;;
    --all) all=true; shift; continue ;;
  esac
  [ $# -ge 2 ] || { echo "$1 needs a value" >&2; usage; }
  case $1 in
    --service) service=$2 ;;
    --volume) wanted_volume=$2 ;;
    --target) target=$2 ;;
    --archive) archive=$2 ;;
    *) echo "unknown option $1" >&2; usage ;;
  esac
  shift 2
done
if $all; then
  if [ -n "$service" ] || [ -n "$wanted_volume" ] || [ -n "$archive" ] || $list || $check; then
    echo "--all backs up every volume, so it only takes --target" >&2
    exit 2
  fi
elif [ -z "$service" ]; then
  echo "--service or --all is required" >&2
  usage
fi
if $list && $check; then
  echo "choose --list or --check, not both" >&2
  exit 2
fi
if { $list || $check; } && [ -n "$archive" ]; then
  echo "--list and --check change nothing, so they can't take --archive" >&2
  exit 2
fi
if [ -n "$archive" ] && [[ ! $archive =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]]; then
  echo "--archive must be lowercase letters, digits and hyphens, such as before-update" >&2
  exit 2
fi

if [ -n "$target" ]; then
  use_target "$target"
  targets=("$target")
else
  IFS='|' read -ra targets <<<"$BACKUP_TARGETS"
fi

# Backs up the volume to each target in turn, stopping its running containers once for all of them
backup_volume() {
  local name=$1 mountpoint target repo rc=0
  mountpoint=$(docker volume inspect --format '{{.Mountpoint}}' "$name") || return 1
  # Open every repository first, so an unreachable target doesn't stop the service for nothing
  for target in "${targets[@]}"; do
    use_target "$target" || return 1
    repo=$(repo_url "$name") || return 1
    open_repo "$repo" || return 1
  done
  stop_containers "$name" || return 1

  for target in "${targets[@]}"; do
    echo "Backing up volume $name to $target"
    use_target "$target" || { rc=1; break; }
    repo=$(repo_url "$name") || { rc=1; break; }
    if ! restic --repo "$repo" backup --host "$BACKUP_HOST" "$mountpoint"; then
      echo "backup of volume $name to $target failed" >&2
      rc=1
      break
    fi
  done

  # Start them before moving on, so services sharing a role are never down together
  start_containers || rc=1
  return "$rc"
}

# Archives are rehosted, so forgetting by this host leaves them alone.
# Prune weekly, like VolSync; it's slow on the NAS.
forget_old() {
  local target repo prune=()
  if [ "$(date -u +%u)" -eq 7 ]; then
    prune=(--prune)
  fi
  for target in "${targets[@]}"; do
    use_target "$target" || return 1
    repo=$(repo_url "$1") || return 1
    restic --repo "$repo" forget --host "$BACKUP_HOST" --keep-daily 7 --keep-weekly 4 --keep-monthly 6 "${prune[@]}" || return 1
  done
}

if $all; then
  take_lock
  # TODO(#167): Report each result the way the cluster's backups do; for now it's journal lines and the unit's exit status
  volumes=$(docker volume ls --quiet --filter label=homelab.backup=true)
  failed=0
  for name in $volumes; do
    if ! backup_volume "$name"; then
      echo "failed to back up volume $name to ${targets[*]}" >&2
      failed=1
    elif ! forget_old "$name"; then
      echo "backed up volume $name to ${targets[*]}, but failed to forget old snapshots" >&2
      failed=1
    else
      echo "backed up volume $name to ${targets[*]}"
    fi
  done
  exit "$failed"
fi

find_volume "$service" "$wanted_volume"

# Before anything reads the repositories or the containers: restic check and prune lock a
# repository outright, and a running backup has the containers stopped
take_lock

if $list; then
  list_backups "$volume" "${targets[@]}"
  exit 0
fi

if $check; then
  # Stops at the first failure, which restic explains
  for target in "${targets[@]}"; do
    echo "Checking $volume at $target"
    use_target "$target"
    restic --repo "$(repo_url "$volume")" check
  done
  exit 0
fi

# Checks every target first, so a taken name doesn't leave some archived and some not
if [ -n "$archive" ]; then
  for target in "${targets[@]}"; do
    use_target "$target"
    repo=$(repo_url "$volume")
    count=$(archive_snapshots "$repo" "$archive" | jq length)
    if [ "$count" -ne 0 ]; then
      echo "$volume already has an archive named $archive at $target; choose another name" >&2
      exit 1
    fi
  done
fi

running=$(docker ps --format '{{.Names}}' --filter "volume=$volume")
if [ -n "$running" ]; then
  cat <<EOF
Service:  $service
Volume:   $volume
Targets:  ${targets[*]}${archive:+
Archive:  $archive}

This stops $(paste -s -d ' ' <<<"$running") until the backup finishes.
EOF
  confirm
fi

if ! backup_volume "$volume"; then
  echo "failed to back up volume $volume to ${targets[*]}" >&2
  exit 1
fi
echo "Backed up volume $volume to ${targets[*]}"

if [ -n "$archive" ]; then
  archived=()
  for target in "${targets[@]}"; do
    use_target "$target"
    repo=$(repo_url "$volume")
    # Names the backup just taken, then moves it out of retention's reach; the lock keeps it the latest
    if ! restic --repo "$repo" tag --host "$BACKUP_HOST" --add "$archive" latest >/dev/null \
      || ! restic --repo "$repo" rewrite --new-host archive --forget --host "$BACKUP_HOST" --tag "$archive" latest >/dev/null; then
      echo "couldn't archive as $archive at $target; archived at: ${archived[*]:-none}" >&2
      # Targets go in order, so the rest are the ones not archived
      echo "back up again with --archive $archive and --target for each of: ${targets[*]:${#archived[@]}}" >&2
      exit 1
    fi
    archived+=("$target")
    echo "Archived as $archive at $target"
  done
fi
