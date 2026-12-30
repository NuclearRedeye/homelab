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
#
# BACKUPS shows each target's newest backup taken while the volume held its claim, and
# any archives. SAFE is yes only if every target has one. A removed service's backups
# can't be seen from the cluster, so they show as unknown.
set -euo pipefail

# shellcheck source=scripts/libs/volsync.sh
source "$(dirname "$0")/libs/volsync.sh"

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

namespaces=$(kubectl get namespaces -o json | jq -c '[.items[].metadata.name]')

leftovers=$(jq -cn --argjson pvs "$pvs" --argjson pvcs "$pvcs" --argjson mounted "$mounted" \
  --argjson kustomizations "$kustomizations" --argjson resources "$resources" '
  INDEX($pvs[]; .name) as $pv_by_name | INDEX($pvcs[]; .claim) as $pvc_by_claim
  | def kib_to_size: if . == null then null elif . % 1048576 == 0 then "\(. / 1048576)Gi" else "\(. / 1024 | round)Mi" end;
  # When a newer volume took the claim, so later backups are of that one.
  def replaced: $pvc_by_claim[.claim // ""].volume as $volume
    | if $volume and $volume != .volume then $pv_by_name[$volume].created else null end;
  [
    ($pvs[] | select(.linstor and (.phase | IN("Released", "Failed")))
     | {volume: .name, size, created, claim, why: "PV \(.phase)"}),
    # A Flux PVC whose Kustomization is gone was left by a removed service whose namespace lives elsewhere.
    ($pvcs[] | select(.kustomization and (.kustomization | IN($kustomizations[]) | not))
     | select(.volume and (.claim | IN($mounted[]) | not))
     | $pv_by_name[.volume] as $pv | select($pv.linstor)
     | {volume: $pv.name, size: $pv.size, created: $pv.created, claim, why: "Kustomization \(.kustomization) gone"}),
    ($resources[] | select($pv_by_name[.name] == null)
     # Its claim still waiting for a PV, or bound to it, means the CSI driver is still making it.
     | .name as $name | $pvc_by_claim[.claim // ""] as $pvc
     | select($pvc == null or ($pvc.volume | IN(null, $name) | not))
     | {volume: .name, size: (.size_kib | kib_to_size), created: null, claim, why: "no PV"})
  ] | map(. + {replaced: replaced})')

# Prints the leftover's backups and whether it's safe to delete, as TSV.
#   backups_of LEFTOVER_JSON
backups_of() {
  local leftover=$1 namespace claim created replaced sources rs found backups='' safe=yes
  namespace=$(jq -r '.claim // "" | split("/")[0]' <<<"$leftover")
  claim=$(jq -r '.claim // "" | split("/")[1] // ""' <<<"$leftover")
  created=$(jq -r '.created // ""' <<<"$leftover")
  replaced=$(jq -r '.replaced // ""' <<<"$leftover")
  # A removed service's backups are out of reach, and without a creation time an older volume's would count.
  if [[ -z $claim || -z $created ]] || ! jq -e --arg namespace "$namespace" 'index($namespace)' <<<"$namespaces" >/dev/null; then
    printf 'unknown\tno\n'
    return
  fi
  sources=$(kubectl -n "$namespace" get replicationsources -o json \
    | jq -r --arg claim "$claim" '.items[] | select(.spec.sourcePVC == $claim) | .metadata.name')
  [[ -n $sources ]] || { printf 'not backed up\tno\n'; return; }
  for rs in $sources; do
    # rclone can log to stderr too, which shares the pod log; restic prints the JSON as one line.
    found=$(run_restic "$namespace" "$rs" snapshots --json | grep '^\[' | tail -n 1 \
      | jq -r --arg from "$created" --arg until "$replaced" "$restore_time"'
        [.[] | (.time | restore_time) as $time | select($time >= $from and ($until == "" or $time < $until))
         | {time: $time, archive: (if .hostname == "archive" then .tags // [] | join(",") else null end)}]
        | if length == 0 then "none" else
            (max_by(.time).time[:10]) + ([.[].archive // empty] | if length > 0 then " (archives \(join(", ")))" else "" end)
          end')
    [[ $found != none ]] || safe=no
    backups+="${backups:+, }${rs#"$claim"-} $found"
  done
  printf '%s\t%s\n' "$backups" "$safe"
}

while IFS= read -r leftover; do
  # Not read from a process substitution, so a failed restic run stops the script.
  result=$(backups_of "$leftover")
  jq -r --arg backups "${result%$'\t'*}" --arg safe "${result##*$'\t'}" \
    '[.volume, .size, (.created // "")[:10], .claim, .why, $backups, $safe]
     | map(if . == null or . == "" then "-" else . end) | @tsv' <<<"$leftover"
done < <(jq -c '.[]' <<<"$leftovers") \
  | { printf 'VOLUME\tSIZE\tCREATED\tLAST CLAIM\tWHY\tBACKUPS\tSAFE\n'; cat; } | column -t -s $'\t'
