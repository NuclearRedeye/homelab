#!/usr/bin/env bash
# Fails if Alertmanager's receivers use a template that won't render once deployed. Run inside the dev shell:
#   nix develop -c scripts/check-alertmanager-templates.sh
# Alertmanager only resolves templates when it sends, so a broken one loads fine and loses notifications.
set -euo pipefail

cd "$(dirname "$0")/.."

app=kubernetes/apps/victoria-metrics/app
templates=$app/alertmanager-templates

failed=0
fail() {
  echo "$1: $2" >&2
  if [[ -n ${GITHUB_ACTIONS:-} ]]; then echo "::error file=$1::$2"; fi
  failed=1
}

# Every file must reach the pod: built into the ConfigMap and mounted by VMAlertmanager.
files=$(find "$templates" -name '*.tmpl' -exec basename {} \; | sort)
generated=$(yq '.configMapGenerator[] | select(.name == "alertmanager-templates") | .files[]' "$app/kustomization.yaml" \
  | xargs -n1 basename | sort)
mounted=$(yq '.spec.values.alertmanager.spec.templates[] | select(.name == "alertmanager-templates") | .key' "$app/release.yaml" | sort)
[[ $files == "$generated" ]] || fail "$app/kustomization.yaml" "configMapGenerator files don't match $templates/*.tmpl"
[[ $files == "$mounted" ]] || fail "$app/release.yaml" "alertmanager.spec.templates keys don't match $templates/*.tmpl"

names=$(yq '.spec.values.alertmanager.config.receivers' "$app/release.yaml" \
  | grep -oE '\{\{ *template "[^"]+"' | sed -E 's/.*"([^"]+)"/\1/' | sort -u)
[[ -n $names ]] || fail "$app/release.yaml" "no receiver uses a template; has the config moved?"

# Renders against amtool's example alert, with the built-in templates loaded too.
for name in $names; do
  amtool template render --template.glob="$templates/*.tmpl" --template.text="{{ template \"$name\" . }}" >/dev/null \
    || fail "$app/release.yaml" "template \"$name\" doesn't render from $templates"
done

exit "$failed"
