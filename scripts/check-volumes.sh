#!/usr/bin/env bash
# Fails if a Docker service could keep data outside a volume labelled for backup (BAK-001).
# Checks every compose file in the repo, or the files given. Run inside the dev shell:
#   nix develop -c scripts/check-volumes.sh [FILE...]
# It can't see data written inside a container outside any mount; that's lost on recreate.
set -euo pipefail

failed=0
fail() {
  echo "$1: $2" >&2
  if [[ -n ${GITHUB_ACTIONS:-} ]]; then echo "::error file=$1::$2"; fi
  failed=1
}

files=("$@")
if [[ ${#files[@]} -eq 0 ]]; then
  # Only without arguments, so files given on the command line still resolve
  cd "$(dirname "$0")/.."
  mapfile -t files < <(find . -path ./.git -prune -o -type f \
    \( -name 'compose*.y*ml' -o -name 'docker-compose*.y*ml' \) -print | sort)
  files=("${files[@]#./}")
fi

for file in "${files[@]}"; do
  # Pinned to the YAML spec's merge keys, which a later yq makes the default
  compose=$(yq --yaml-fix-merge-anchor-to-spec=true -o=json '.' "$file" 2>/dev/null) \
    || { fail "$file" "isn't valid YAML"; continue; }

  # Services pulled from other files would go unchecked
  while IFS= read -r problem; do
    fail "$file" "$problem"
  done < <(jq -r '
    (if .include then "include pulls in files this check doesn'"'"'t read; put the services here" else empty end),
    ((.services // {}) | to_entries[]
      | select(.value.extends.file?)
      | "service \(.key) extends a service in \(.value.extends.file), which this check doesn'"'"'t read")' <<<"$compose")

  # The label is an explicit choice, like the cluster's homelab/backup annotation
  while IFS= read -r problem; do
    fail "$file" "$problem"
  done < <(jq -r '(.volumes // {}) | to_entries[] | .key as $volume | (.value // {})
    | if .external then
        "volume \($volume) is external, so it can'"'"'t carry the homelab.backup label; declare it here"
      elif (.driver // "local") != "local" or .driver_opts then
        # A bind through driver_opts is unmounted while the backup has the service stopped, so it backs up empty
        "volume \($volume) sets driver or driver_opts; use a plain local volume"
      elif (.labels | type) == "array" then
        "volume \($volume) lists its labels; use the map form, homelab.backup: \"true\" or \"false\""
      elif (.labels // {})["homelab.backup"] | tostring | IN("true", "false") | not then
        "volume \($volume) needs a homelab.backup label of \"true\" or \"false\""
      else empty end' <<<"$compose")

  # Read-only bind mounts can't hold service data; anything written goes in a named volume
  while IFS= read -r problem; do
    fail "$file" "$problem"
  done < <(jq -r '(.services // {}) | to_entries[] | .key as $service
    | (if .value.volumes_from then
        "service \($service) uses volumes_from, which can bring in unlabelled volumes; mount labelled named volumes instead"
      else empty end),
      ((.value.volumes // [])[]
      | if type == "string" then
          split(":") as $parts
          | if ($parts | length) == 1 then
              "service \($service) has an anonymous volume at \(.); use a labelled named volume"
            elif ($parts[0] | test("^[/.~$]")) and (($parts[2] // "") | split(",") | index("ro") | not) then
              "service \($service) bind mounts \(.) read-write; make it :ro or use a labelled named volume"
            else empty end
        elif .type == "bind" and (.read_only | tostring) != "true" then
          "service \($service) bind mounts \(.source) at \(.target) read-write; set read_only or use a labelled named volume"
        elif .type == "volume" and (.source // "") == "" then
          "service \($service) has an anonymous volume at \(.target); use a labelled named volume"
        else empty end)' <<<"$compose")
done

exit "$failed"
