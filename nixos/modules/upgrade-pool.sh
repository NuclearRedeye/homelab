# Exits 1, so systemd skips the upgrade, unless this host's pool can spare it for a reboot.
# Any error exits 255 instead, which fails the unit, so a broken check isn't silent.
# The marker tells the record a broken check from a failed upgrade, so it doesn't halt the pool.
broken() {
  touch "$CHECK_BROKEN_FILE"
  exit 255
}
rm -f "$CHECK_BROKEN_FILE"
# errtrace carries the trap into the pool's function, which would otherwise exit with the error's own status.
set -o errtrace
trap broken ERR

check_k3s() {
  nodes=$(k3s kubectl get nodes -o json)

  # A cordon anywhere, this node included, means someone is working on the cluster
  unready=$(jq -r --arg self "$NODE_NAME" '
    [ .items[]
      | select((.spec.unschedulable // false)
          or (.metadata.name != $self and (any(.status.conditions[]?; .type == "Ready" and .status == "True") | not)))
      | .metadata.name ]
    | join(", ")' <<<"$nodes")
  if [ -n "$unready" ]; then
    echo "Skipping upgrade: not ready or cordoned: $unready"
    exit 1
  fi

  # Halts on another node's failed or pending upgrade (UPG-009), as copied to its Node object.
  # A node that's paused or off main is out of the rollout.
  # A node whose own upgrade hasn't succeeded may retry, so two failed nodes can't block each other.
  halted=$(jq -r --arg self "$NODE_NAME" '
    (.items[] | select(.metadata.name == $self) | .metadata.annotations["homelab/upgrade-result"] // "success") as $own
    | [ .items[]
      | .metadata.name as $name
      | (.metadata.annotations // {}) as $a
      | select($own == "success" and $name != $self
          and ($a["homelab/upgrade-result"] // "success") != "success"
          and $a["homelab/upgrade-paused"] == null
          and ($a["homelab/upgrade-target"] // "main") == "main")
      | "\($name) is \($a["homelab/upgrade-result"])" ]
    | join(", ")' <<<"$nodes")
  if [ -n "$halted" ]; then
    echo "Skipping upgrade: last upgrade hasn't succeeded on $halted"
    exit 1
  fi

  # Every node holds a replica of every volume, so this node sees all of them, its peers' too.
  # Diskless only counts for clients; a detached replica reports it too.
  short=$(drbdsetup status --json | jq -r '
    [ .[]
      | .name as $res
      | (.devices[] | select(."disk-state" == "UpToDate" or (."disk-state" == "Diskless" and .client) | not) | "\($res) here is \(."disk-state")"),
        (.connections[] | .name as $peer | .peer_devices[] | select(."peer-disk-state" == "UpToDate" or (."peer-disk-state" == "Diskless" and ."peer-client") | not) | "\($res) on \($peer) is \(."peer-disk-state")") ]
    | join(", ")')
  if [ -n "$short" ]; then
    echo "Skipping upgrade: replicas short of UpToDate: $short"
    exit 1
  fi

  echo "Cluster can spare this node; upgrading"
}

case "$POOL" in
  "")
    echo "Not in a pool; upgrading"
    ;;
  k3s)
    check_k3s
    ;;
  *)
    echo "No checks for pool $POOL" >&2
    broken
    ;;
esac
