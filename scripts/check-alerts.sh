#!/usr/bin/env bash
# Fails if an alert rule or its runbook breaks the conventions in #311. Run inside the dev shell:
#   nix develop -c scripts/check-alerts.sh
set -euo pipefail

cd "$(dirname "$0")/.."

alerts=kubernetes/apps/victoria-metrics/config/alerts
runbooks=docs/runbooks/alerts
runbook_base=https://github.com/NuclearRedeye/homelab/blob/main/$runbooks
# Sections from the prometheus-operator runbooks, in order.
sections='## Meaning|## Impact|## Diagnosis|## Mitigation'

failed=0
fail() {
  echo "$1: $2" >&2
  if [[ -n ${GITHUB_ACTIONS:-} ]]; then echo "::error file=$1::$2"; fi
  failed=1
}

shopt -s nullglob
for file in "$alerts"/*.yaml; do
  name=$(basename "$file" .yaml)
  [[ $name == kustomization ]] && continue
  if [[ $name == *.test ]]; then
    [[ -f $alerts/${name%.test}.yaml ]] || fail "$file" "no alert rule at $alerts/${name%.test}.yaml"
    continue
  fi
  test=$alerts/$name.test.yaml
  if [[ -f $test ]]; then
    cases=$(yq -o=json "[(.tests // [])[] | (.alert_rule_test // [])[] | select(.alertname == \"$name\")]" "$test")
    [[ $(jq '[.[] | select((.exp_alerts // []) | length > 0)] | length' <<<"$cases") -gt 0 \
      && $(jq '[.[] | select((.exp_alerts // []) | length == 0)] | length' <<<"$cases") -gt 0 ]] \
      || fail "$test" "must check $name both firing and not firing"
  else
    fail "$file" "no test at $test"
  fi
  # Tests read the file as written, so Flux mustn't change it on the way to the cluster.
  # shellcheck disable=SC2016 # matches the literal ${
  grep -q '\${' "$file" && fail "$file" "must not use Flux substitutions"

  if [[ $(yq ea '[.] | length' "$file") != 1 || $(yq '.kind' "$file") != VMRule ]]; then
    fail "$file" "must hold one VMRule"
    continue
  fi
  if [[ $(yq '(.spec.groups | length) == 1 and (.spec.groups[0].rules | length) == 1' "$file") != true ]]; then
    fail "$file" "must hold one group with one rule"
    continue
  fi
  rule=$(yq -o=json '.spec.groups[0].rules[0]' "$file")

  [[ $name =~ ^[A-Z][A-Za-z0-9]*$ ]] || fail "$file" "alert name must be UpperCamelCase"
  alert=$(jq -r '.alert // ""' <<<"$rule")
  [[ $alert == "$name" ]] || fail "$file" "file name must match the alert, $alert"
  # Kubernetes names can't hold capitals, so NodeCPUHighUsage becomes node-cpu-high-usage.
  kebab=$(sed -E 's/([a-z0-9])([A-Z])/\1-\2/g; s/([A-Z])([A-Z][a-z])/\1-\2/g' <<<"$name" | tr '[:upper:]' '[:lower:]')
  [[ $(yq '.metadata.name' "$file") == "$kebab" ]] || fail "$file" "metadata.name must be $kebab"

  [[ $(yq '.spec.groups[0].name' "$file") =~ ^(infrastructure|services)$ ]] \
    || fail "$file" "group must be infrastructure or services"
  severity=$(jq -r '.labels.severity // ""' <<<"$rule")
  [[ $severity =~ ^(critical|warning|info)$ ]] || fail "$file" "severity must be critical, warning or info"

  for annotation in summary description runbook_url; do
    [[ -n $(jq -r --arg a "$annotation" '.annotations[$a] // ""' <<<"$rule") ]] \
      || fail "$file" "missing the $annotation annotation"
  done
  [[ $(jq -r '.annotations.runbook_url // ""' <<<"$rule") == "$runbook_base/$name.md" ]] \
    || fail "$file" "runbook_url must be $runbook_base/$name.md"
  [[ -f $runbooks/$name.md ]] || fail "$file" "no runbook at $runbooks/$name.md"

  comment=$(yq '. | head_comment' "$file")
  if [[ ${comment%%$'\n'*} =~ ^When\ .+,\ send\ an?\ ([a-z]+)\.$ ]]; then
    [[ ${BASH_REMATCH[1]} == "$severity" ]] || fail "$file" "comment says ${BASH_REMATCH[1]}, but severity is $severity"
    [[ $comment == *$'\n'* ]] || fail "$file" "comment must say why after its first line"
  else
    fail "$file" "must start with a comment: When <condition>, send a <severity>."
  fi

  # A file left out of the kustomization never deploys.
  [[ -f $alerts/kustomization.yaml && -n $(yq ".resources[] | select(. == \"$name.yaml\")" "$alerts/kustomization.yaml") ]] \
    || fail "$file" "not listed in $alerts/kustomization.yaml"
done

for runbook in "$runbooks"/*.md; do
  name=$(basename "$runbook" .md)
  [[ -f $alerts/$name.yaml ]] || fail "$runbook" "no alert rule at $alerts/$name.yaml"
  [[ $(grep -xE "$sections" "$runbook" | paste -sd '|' -) == "$sections" ]] \
    || fail "$runbook" "sections must be ${sections//|/, }, in that order"
done

exit "$failed"
