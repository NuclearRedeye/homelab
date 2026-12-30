#!/usr/bin/env bash
# Lists LINSTOR volumes left behind when their claim or service went, changing nothing.
#
# Usage: prune-volumes.sh
#
# linstor-replicated keeps a volume when its PVC goes (Retain), and Flux never prunes
# a backed-up PVC, so these use thin-pool space until removed by hand. It lists:
#   - Released PVs, whose PVC is gone, and Failed ones, whose reclaim failed;
#   - PVCs made by a Flux Kustomization that no longer exists, which no pod mounts;
#   - LINSTOR resources made by the CSI driver that have no PV.
set -euo pipefail

usage() {
  sed -n '2,/^set /{/^#/s/^# \{0,1\}//p;}' "$0" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case $1 in
    --help) usage ;;
    *) echo "unknown option $1" >&2; usage ;;
  esac
done

linstor() { kubectl -n piraeus-datastore exec deploy/linstor-controller -- linstor -m --output-version v1 "$@"; }

# Each trimmed to what the list needs, so they stay small enough to pass to jq as arguments.
# LINSTOR first: the CSI driver makes a resource before its PV, so a PV read later can't be missing for it.
resources=$(linstor volume-definition list | jq -c '[.[][]
  | select((.name | startswith("pvc-")) and (.flags // [] | index("DELETE") | not))
  | .props as $props | {
    name, size_kib: ([(.volume_definitions // [])[].size_kib] | add),
    claim: (if $props["Aux/csi.storage.k8s.io/pvc/name"] then
      "\($props["Aux/csi.storage.k8s.io/pvc/namespace"])/\($props["Aux/csi.storage.k8s.io/pvc/name"])" else null end)}]')
pvs=$(kubectl get pv -o json | jq -c '[.items[] | {
  name: .metadata.name, created: .metadata.creationTimestamp, phase: .status.phase,
  linstor: (.spec.csi.driver == "linstor.csi.linbit.com"), size: .spec.capacity.storage,
  claim: (.spec.claimRef | if . then "\(.namespace)/\(.name)" else null end)}]')
pvcs=$(kubectl get pvc -A -o json | jq -c '[.items[] | (.metadata.labels // {}) as $labels | {
  claim: "\(.metadata.namespace)/\(.metadata.name)", volume: .spec.volumeName,
  kustomization: (if $labels["kustomize.toolkit.fluxcd.io/name"] then
    "\($labels["kustomize.toolkit.fluxcd.io/namespace"])/\($labels["kustomize.toolkit.fluxcd.io/name"])" else null end)}]')
mounted=$(kubectl get pods -A -o json | jq -c '[.items[] | select(.status.phase != "Succeeded" and .status.phase != "Failed")
  | .metadata.namespace as $namespace | .spec.volumes[]? | select(.persistentVolumeClaim)
  | "\($namespace)/\(.persistentVolumeClaim.claimName)"] | unique')
kustomizations=$(kubectl get kustomizations -A -o json | jq -c '[.items[] | "\(.metadata.namespace)/\(.metadata.name)"]')

jq -rn --argjson pvs "$pvs" --argjson pvcs "$pvcs" --argjson mounted "$mounted" \
  --argjson kustomizations "$kustomizations" --argjson resources "$resources" '
  INDEX($pvs[]; .name) as $pv_by_name | INDEX($pvcs[]; .claim) as $pvc_by_claim
  | def kib_to_size: if . == null then null elif . % 1048576 == 0 then "\(. / 1048576)Gi" else "\(. / 1024 | round)Mi" end;
  (
    ($pvs[] | select(.linstor and (.phase | IN("Released", "Failed")))
     | [.name, .size, .created[:10], .claim, "PV \(.phase)"]),
    # A Flux PVC whose Kustomization is gone was left by a removed service whose namespace lives elsewhere.
    ($pvcs[] | select(.kustomization and (.kustomization | IN($kustomizations[]) | not))
     | select(.volume and (.claim | IN($mounted[]) | not))
     | $pv_by_name[.volume] as $pv | select($pv.linstor)
     | [$pv.name, $pv.size, $pv.created[:10], .claim, "Kustomization \(.kustomization) gone"]),
    ($resources[] | select($pv_by_name[.name] == null)
     # Its claim still waiting for a PV, or bound to it, means the CSI driver is still making it.
     | .name as $name | $pvc_by_claim[.claim // ""] as $pvc
     | select($pvc == null or ($pvc.volume | IN(null, $name) | not))
     | [.name, (.size_kib | kib_to_size), null, .claim, "no PV"])
  ) | map(. // "-") | @tsv' | { printf 'VOLUME\tSIZE\tCREATED\tLAST CLAIM\tWHY\n'; cat; } | column -t -s $'\t'
