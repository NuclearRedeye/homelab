#!/usr/bin/env bash
# Runs each alert rule's vmalert-tool tests against the rule as deployed. Run inside the dev shell:
#   nix develop -c scripts/test-alerts.sh
set -euo pipefail

cd "$(dirname "$0")/.."

alerts=kubernetes/apps/victoria-metrics/config/alerts

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# vmalert-tool reads plain rule files, so each test runs against its VMRule's spec.
files=()
shopt -s nullglob
for test in "$alerts"/*.test.yaml; do
  name=$(basename "$test" .test.yaml)
  yq '.spec' "$alerts/$name.yaml" > "$scratch/$name.rules.yaml"
  yq ".rule_files = [\"$scratch/$name.rules.yaml\"]" "$test" > "$scratch/$name.test.yaml"
  files+=(--files "$scratch/$name.test.yaml")
done

if [[ ${#files[@]} -eq 0 ]]; then
  echo "No alert tests found"
  exit 0
fi
vmalert-tool unittest "${files[@]}"
