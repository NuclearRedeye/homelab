#!/usr/bin/env bash
# Shows or changes the upgrade overrides on NixOS hosts, as docs/adr/0008-host-upgrade-state-in-local-files.md describes.
#
# Usage: upgrades.sh status [--host NAME | --pool NAME | --all]
#        upgrades.sh pause  (--host NAME | --pool NAME | --all) --reason TEXT
#        upgrades.sh resume (--host NAME | --pool NAME | --all)
#        upgrades.sh target (--host NAME | --pool NAME | --all) --ref REF
#   status  each host's revision, target, pause, last upgrade and whether a reboot is waiting
#   pause   skips the hosts' upgrades until resumed; the reason shows in the status
#   resume  removes a pause
#   target  follows a branch or full SHA instead of main; --ref main follows main again
#   --host  one host, as named in nixosConfigurations; also its ssh name
#   --pool  every host in the pool, as set by homelab.upgrades.pool
#   --all   every host; the default for status
#
# Hosts, pools and paths come from the flake, so this needs no list of its own.
# The status is what each host last published, which follows a change within seconds.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
repo=https://github.com/NuclearRedeye/homelab
ssh_opts=(-o ConnectTimeout=5)

usage() {
  sed -n '2,/^set /{/^#/s/^# \{0,1\}//p;}' "$0" >&2
  exit 2
}

[[ $# -ge 1 ]] || usage
command=$1
shift
case $command in
  status | pause | resume | target) ;;
  --help) usage ;;
  *) echo "unknown command $command" >&2; usage ;;
esac

host='' pool='' all=false reason='' ref=''
while [[ $# -gt 0 ]]; do
  case $1 in
    --help) usage ;;
    --all) all=true; shift; continue ;;
  esac
  [[ $# -ge 2 ]] || { echo "$1 needs a value" >&2; usage; }
  case $1 in
    --host) host=$2 ;;
    --pool) pool=$2 ;;
    --reason) reason=$2 ;;
    --ref) ref=$2 ;;
    *) echo "unknown option $1" >&2; usage ;;
  esac
  shift 2
done

[[ $command != status || -n $host$pool ]] || all=true
picked=0
[[ -z $host ]] || picked=$((picked + 1))
[[ -z $pool ]] || picked=$((picked + 1))
! $all || picked=$((picked + 1))
[[ $picked -eq 1 ]] || { echo "Pick one of --host, --pool or --all" >&2; usage; }

# One line, trimmed, as the host shows only the first line and a tab would break the status table
reason=${reason//[$'\t\n']/ }
reason=${reason#"${reason%%[![:space:]]*}"}
reason=${reason%"${reason##*[![:space:]]}"}
[[ $command != pause || -n $reason ]] || { echo "--reason is required" >&2; usage; }
[[ $command != target || -n $ref ]] || { echo "--ref is required" >&2; usage; }

config=$(nix eval --json "$root#nixosConfigurations" --apply 'builtins.mapAttrs (_: c: {
  inherit (c.config.homelab.upgrades) pool stateDir targetPattern;
  textfileDir = c.config.homelab.telemetry.textfileDir;
})')
hosts=$(jq -r --arg host "$host" --arg pool "$pool" '
  to_entries[]
  | select(($host == "" or .key == $host) and ($pool == "" or .value.pool == $pool))
  | .key' <<<"$config")
[[ -n $hosts ]] || { echo "No host matches${host:+ --host $host}${pool:+ --pool $pool}" >&2; exit 1; }
setting() { jq -r --arg host "$1" --arg key "$2" '.[$host][$key] // "-"' <<<"$config"; }

if [[ $command == target && $ref != main ]]; then
  pattern=$(setting "$(head -n 1 <<<"$hosts")" targetPattern)
  [[ $ref =~ ^${pattern}$ ]] || { echo "$ref isn't a branch or full SHA the hosts accept" >&2; exit 1; }
  # Checked now, as a missing ref would otherwise only fail the host's next run
  if [[ $ref =~ ^[0-9a-f]{40}$ ]]; then
    git fetch -q --depth=1 "$repo" "$ref" || { echo "Couldn't fetch $ref from $repo; check the SHA and the network" >&2; exit 1; }
  else
    rc=0
    git ls-remote --exit-code --heads "$repo" "refs/heads/$ref" >/dev/null || rc=$?
    [[ $rc -ne 2 ]] || { echo "$ref is neither a full SHA nor a branch on $repo" >&2; exit 1; }
    [[ $rc -eq 0 ]] || { echo "Couldn't reach $repo to check $ref" >&2; exit 1; }
  fi
fi

# Expands the paths, which come from the flake, here on purpose
# shellcheck disable=SC2029
status() {
  local host=$1 dir textfile pool out rc=0 revision target paused reason result recorded reboot
  dir=$(setting "$host" stateDir) textfile=$(setting "$host" textfileDir) pool=$(setting "$host" pool)
  # 3 means the host answered but has published nothing; ssh itself fails with 255
  out=$(ssh "${ssh_opts[@]}" "$host" "cat $textfile/upgrade.prom 2>/dev/null || exit 3; [ ! -e $dir/paused ] || sed 's/^/REASON=/;q' $dir/paused") || rc=$?
  if [[ $rc -ne 0 ]]; then
    printf '%s\t%s\t%s\t-\t-\t-\t-\t-\n' "$host" "$pool" "$([[ $rc -eq 3 ]] && echo 'no status published' || echo unreachable)"
    return 1
  fi
  revision=$(sed -n 's/^upgrade_info{revision="\([^"]*\)".*/\1/p' <<<"$out")
  [[ ! $revision =~ ^([0-9a-f]{7})[0-9a-f]{33}(.*)$ ]] || revision=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
  target=$(sed -n 's/^upgrade_info{.*target="\([^"]*\)".*/\1/p' <<<"$out")
  paused=-
  if [[ $(sed -n 's/^upgrade_paused //p' <<<"$out") == 1 ]]; then
    reason=$(sed -n 's/^REASON=//p' <<<"$out" | sed 's/[[:space:]]*$//')
    paused=${reason:-no reason given}
  fi
  result=$(sed -n 's/^upgrade_last_result{result="\([^"]*\)"} 1$/\1/p' <<<"$out")
  recorded=$(sed -n 's/^upgrade_last_timestamp_seconds //p' <<<"$out")
  [[ -z $recorded ]] || recorded=$(jq -rn --argjson t "$recorded" '$t | todate')
  case $(sed -n 's/^upgrade_reboot_waiting //p' <<<"$out") in
    1) reboot=yes ;;
    0) reboot=no ;;
    *) reboot=- ;;
  esac
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$host" "$pool" "${revision:--}" "${target:--}" "$paused" "${result:--}" "${recorded:--}" "$reboot"
}

# Expands the paths here on purpose; the values travel on stdin, so nothing a person types reaches the remote shell.
# Written beside the folder then moved in, so neither an upgrade nor the path unit sees half a file.
# shellcheck disable=SC2029
write() {
  local host=$1 file=$2 dir
  dir=$(setting "$host" stateDir)
  ssh "${ssh_opts[@]}" "$host" "sudo sh -c 'cat > $dir.$file.tmp && mv $dir.$file.tmp $dir/$file'"
}
# shellcheck disable=SC2029
remove() { ssh "${ssh_opts[@]}" "$1" sudo rm -f "$(setting "$1" stateDir)/$2"; }

change() {
  local host=$1
  case $command in
    pause) write "$host" paused <<<"$reason" && echo "$host: paused, $reason" ;;
    resume) remove "$host" paused && echo "$host: resumed" ;;
    target)
      if [[ $ref == main ]]; then
        remove "$host" target && echo "$host: following main"
      else
        write "$host" target <<<"TARGET=$ref" && echo "$host: following $ref"
      fi
      ;;
  esac
}

# Carries on past a host it can't reach, so one down host doesn't stop the rest, then fails at the end
failed=false
if [[ $command == status ]]; then
  rows=$'HOST\tPOOL\tREVISION\tTARGET\tPAUSED\tRESULT\tRECORDED\tREBOOT WAITING\n'
  for h in $hosts; do
    row=$(status "$h") || failed=true
    rows+=$row$'\n'
  done
  column -t -s $'\t' <<<"${rows%$'\n'}"
else
  for h in $hosts; do change "$h" || { echo "$h: not changed" >&2; failed=true; }; done
fi
! $failed
