# Records the revision this node runs, and whether it came up cleanly, on its Node object for the other nodes to read.
# "upgrade" runs as nixos-upgrade's ExecStopPost; "boot" runs once the boot has settled.
# "check" runs as nixos-upgrade's ExecCondition: exit 1 skips the run, and any error exits 255 to fail it.

record() {
  local result=$1 revision recorded
  # The live system's nixos-version, not this script's, which may be from the generation just replaced
  revision=$(/run/current-system/sw/bin/nixos-version --configuration-revision || echo unknown)
  recorded=$(date -u +%FT%TZ)

  # A switch can restart k3s, so give the API up to five minutes to come back
  for _ in $(seq 15); do
    if k3s kubectl annotate node "$NODE_NAME" --overwrite --request-timeout=10s \
      "homelab/upgrade-result=$result" "homelab/upgrade-revision=$revision" "homelab/upgrade-recorded=$recorded"; then
      echo "Recorded $result on $revision"
      return 0
    fi
    sleep 10
  done

  echo "Couldn't record $result on $revision"
  return 1
}

case "${1:-}" in
  upgrade)
    case "${SERVICE_RESULT:-}" in
      "")
        echo "SERVICE_RESULT is unset; this runs as nixos-upgrade's ExecStopPost" >&2
        exit 2
        ;;
      exec-condition)
        echo "Upgrade skipped; keeping the last record"
        exit 0
        ;;
      success) ;;
      *)
        record failed
        exit
        ;;
    esac

    # A reboot, or a run outside the reboot window, leaves the new generation for the next boot to record
    if [ "$(readlink -f /run/current-system)" != "$(readlink -f /nix/var/nix/profiles/system)" ]; then
      echo "New generation waits for the next boot, which records it"
      exit 0
    fi
    record success
    ;;
  boot)
    failed=$(systemctl list-units --failed --plain --no-legend | cut -d ' ' -f 1 | paste -sd ' ' -)
    if [ -n "$failed" ]; then
      echo "Units failed during boot: $failed"
      record failed
    else
      record success
    fi
    ;;
  check)
    trap 'exit 255' ERR
    nodes=$(k3s kubectl get nodes -o json --request-timeout=10s)

    paused=$(jq -r --arg self "$NODE_NAME" '
      .items[] | .metadata | select(.name == $self) | (.annotations // {})
      | if has("homelab/upgrades-paused") then "paused: \(.["homelab/upgrades-paused"])" else empty end' <<<"$nodes")
    if [ -n "$paused" ]; then
      echo "Skipping upgrade: this node is $paused"
      exit 1
    fi

    # A pause takes a node out of the rollout, so its failure no longer holds the others (UPG-009)
    failed=$(jq -r --arg self "$NODE_NAME" '
      [ .items[] | .metadata | select(.name != $self) | select(.annotations // {}
        | .["homelab/upgrade-result"] == "failed" and (has("homelab/upgrades-paused") | not)) | .name ]
      | join(", ")' <<<"$nodes")
    if [ -n "$failed" ]; then
      echo "Skipping upgrade: last upgrade failed on $failed"
      exit 1
    fi

    echo "No other node's last upgrade failed"
    ;;
  *)
    echo "Usage: k3s-upgrade-state upgrade|boot|check" >&2
    exit 2
    ;;
esac
