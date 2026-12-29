# Exits 1, so systemd skips the upgrade, unless the cluster can spare this node for a reboot.
# Any error exits 255 instead, which fails the unit, so a broken check isn't silent.
trap 'exit 255' ERR

# A cordon anywhere, this node included, means someone is working on the cluster
unready=$(k3s kubectl get nodes -o json | jq -r --arg self "$NODE_NAME" '
  [ .items[]
    | select((.spec.unschedulable // false)
        or (.metadata.name != $self and (any(.status.conditions[]?; .type == "Ready" and .status == "True") | not)))
    | .metadata.name ]
  | join(", ")')
if [ -n "$unready" ]; then
  echo "Skipping upgrade: not ready or cordoned: $unready"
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
