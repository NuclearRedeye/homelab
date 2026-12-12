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

# Backs up the volume to each target in turn, stopping its running containers once for all of them.
# Sets backed_up to when each target it succeeded at finished.
declare -A backed_up
backup_volume() {
  local name=$1 mountpoint target repo rc=0
  backed_up=()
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
    backed_up[$target]=$(date +%s)
  done

  # Start them before moving on, so services sharing a role are never down together
  if ! start_containers; then
    echo "failed to start the containers of volume $name" >&2
    rc=1
  fi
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

# Each target's last successful backup of each volume, when its backups were set up and whether they're paused, for node-exporter to serve (BAK-011)
metrics_file() {
  echo "$BACKUP_METRICS_DIR/docker-volume-backup-$1.prom"
}

# The volume's labels, from its repository path so the two never disagree
metric_labels() {
  local path
  path=$(repo_path "$1") || return 1
  if [[ $path == */* ]]; then
    echo "service=\"${path%%/*}\",volume=\"${path#*/}\""
  else
    echo "service=\"\",volume=\"$path\""
  fi
}

# When the volume was created; its labels can't change, so it's also when its backups were set up.
# Per volume, not per target, so a newly added target counts from the volume's creation.
created_at() {
  local created
  created=$(docker volume inspect --format '{{.CreatedAt}}' "$1") || return 1
  # date reads an empty string as midnight today, which would never fall overdue
  [ -n "$created" ] || return 1
  date -d "$created" +%s
}

# Whether the volume's service is suspended, so its backups are paused and every one kept (BAK-004).
# Suspending masks the service's unit, which shares its Compose project's name.
is_suspended() {
  local path unit state
  path=$(repo_path "$1") || return 1
  [[ $path == */* ]] || return 1
  unit=${path%%/*}.service
  state=$(systemctl is-enabled "$unit" 2>/dev/null) || true
  if [ -z "$state" ] || [ "$state" = not-found ]; then
    echo "no unit named $unit; can't tell if it's suspended" >&2
  fi
  [ "$state" = masked ]
}

# Takes the last success, set-up and paused series; moved into place, so node-exporter never reads half a file
write_metrics() {
  local file
  file=$(metrics_file "$1")
  {
    echo "# HELP backup_last_success_timestamp_seconds When the volume last backed up to the target."
    echo "# TYPE backup_last_success_timestamp_seconds gauge"
    printf '%s' "$2"
    echo "# HELP backup_created_timestamp_seconds When the volume's backups to the target were set up."
    echo "# TYPE backup_created_timestamp_seconds gauge"
    printf '%s' "$3"
    echo "# HELP backup_paused Whether the volume's backups to the target are paused."
    echo "# TYPE backup_paused gauge"
    printf '%s' "$4"
  } >"$file.tmp"
  mv "$file.tmp" "$file"
}

# The time in the target's file for the series the label selector picks, if there is one
last_success() {
  grep -F "backup_last_success_timestamp_seconds{$2} " "$(metrics_file "$1")" 2>/dev/null | cut -d' ' -f2 || true
}

# Every other series of the metric in the target's file
other_metrics() {
  grep "^$2{" "$(metrics_file "$1")" 2>/dev/null | grep -vF "{$3} " || true
}

if $all; then
  take_lock
  volumes=$(docker volume ls --quiet --filter label=homelab.backup=true)
  echo "Backing up $(wc -w <<<"$volumes") volumes to ${targets[*]}"
  failed=0
  # Rewritten whole, so a volume no longer backed up drops out
  declare -A metrics created paused
  for name in $volumes; do
    suspended=0
    if is_suspended "$name"; then
      if ! in_use=$(docker ps --quiet --filter "volume=$name") || [ -n "$in_use" ]; then
        # Its data may still be changing, so new backups aren't copies of the last
        echo "volume $name's service is suspended but may still be in use; backing it up" >&2
        failed=1
      else
        suspended=1
      fi
    fi
    if [ "$suspended" -eq 1 ]; then
      echo "skipped volume $name, as its service is suspended"
      backed_up=()
    else
      backup_volume "$name" || failed=1
    fi
    labels=$(metric_labels "$name") || { failed=1; continue; }
    if ! since=$(created_at "$name"); then
      echo "failed to read when volume $name was created" >&2
      failed=1
    fi
    for target in "${targets[@]}"; do
      selector="$labels,target=\"$target\""
      last=${backed_up[$target]:-}
      if [ -n "$last" ]; then
        echo "backed up volume $name to $target"
      else
        if [ "$suspended" -eq 0 ]; then
          echo "failed to back up volume $name to $target" >&2
        fi
        # Keeps its last success, so the overdue alert counts from there
        last=$(last_success "$target" "$selector")
      fi
      if [ -n "$last" ]; then
        metrics[$target]+="backup_last_success_timestamp_seconds{$selector} $last"$'\n'
      fi
      # Even with no success yet, so the overdue alert can count from it
      if [ -n "$since" ]; then
        created[$target]+="backup_created_timestamp_seconds{$selector} $since"$'\n'
      fi
      paused[$target]+="backup_paused{$selector} $suspended"$'\n'
    done
    # Only once every target has the new backup, so a failing target or a suspended service keeps its old ones
    if [ ${#backed_up[@]} -eq ${#targets[@]} ] && ! forget_old "$name"; then
      echo "failed to forget old snapshots of volume $name" >&2
      failed=1
    fi
  done
  for target in "${targets[@]}"; do
    write_metrics "$target" "${metrics[$target]:-}" "${created[$target]:-}" "${paused[$target]:-}"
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

rc=0
backup_volume "$volume" || rc=1
# Even if another target failed, so a backup by hand after a failed night clears the alert
labels=$(metric_labels "$volume")
if ! since=$(created_at "$volume"); then
  echo "failed to read when volume $volume was created; keeping the time already recorded" >&2
fi
for target in "${!backed_up[@]}"; do
  selector="$labels,target=\"$target\""
  if [ -n "$since" ]; then
    created_lines="$(other_metrics "$target" backup_created_timestamp_seconds "$selector"; echo "backup_created_timestamp_seconds{$selector} $since")"$'\n'
  else
    # An empty selector matches no series, so every line is kept
    created_lines="$(other_metrics "$target" backup_created_timestamp_seconds "")"$'\n'
  fi
  write_metrics "$target" \
    "$(other_metrics "$target" backup_last_success_timestamp_seconds "$selector"; echo "backup_last_success_timestamp_seconds{$selector} ${backed_up[$target]}")"$'\n' \
    "$created_lines" \
    "$(other_metrics "$target" backup_paused "")"$'\n'
done
if [ "$rc" -ne 0 ]; then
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
