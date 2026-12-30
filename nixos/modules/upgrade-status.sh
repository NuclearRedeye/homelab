# Publishes this host's upgrade status for node-exporter (UPG-014), and on k3s nodes copies it to the Node object for the pool check.
# Read from the overrides and record in $UPGRADE_DIR and the live system; see docs/adr/0008-host-upgrade-state-in-local-files.md

revision=$(/run/current-system/sw/bin/nixos-version --configuration-revision || echo unknown)

# Same format nixos-upgrade checks, so a file it would reject shows as invalid rather than main
target=main
if [ -e "$UPGRADE_DIR/target" ]; then
  if [[ "$(< "$UPGRADE_DIR/target")" =~ ^TARGET=($TARGET_PATTERN)$ ]]; then
    target=${BASH_REMATCH[1]}
  else
    target=invalid
  fi
fi

paused=0 reason=""
if [ -e "$UPGRADE_DIR/paused" ]; then
  paused=1
  reason=$(head -n 1 "$UPGRADE_DIR/paused" | sed 's/[[:space:]]*$//')
  # Never blank, so the Node annotation can't be read as unset
  reason=${reason:-no reason given}
fi

result="" recorded="" recorded_at=""
if [ -e "$UPGRADE_DIR/last" ]; then
  result=$(sed -n 's/^RESULT=//p' "$UPGRADE_DIR/last")
  recorded=$(sed -n 's/^RECORDED=//p' "$UPGRADE_DIR/last")
  # An empty or garbled time would otherwise make node-exporter drop the whole file
  if [ -n "$recorded" ]; then
    recorded_at=$(date -d "$recorded" +%s 2>/dev/null) || recorded_at=""
  fi
fi

# Waiting if the newest generation isn't live, or is live but its kernel, initrd or modules need a boot
waiting=0
if [ "$(readlink -f /run/current-system)" != "$(readlink -f /nix/var/nix/profiles/system)" ] ||
  [ "$(readlink -f /run/booted-system/{initrd,kernel,kernel-modules})" != "$(readlink -f /nix/var/nix/profiles/system/{initrd,kernel,kernel-modules})" ]; then
  waiting=1
fi

prom=$TEXTFILE_DIR/upgrade.prom
{
  echo "# HELP upgrade_info The revision this host runs and the target it follows."
  echo "# TYPE upgrade_info gauge"
  echo "upgrade_info{revision=\"$revision\",target=\"$target\"} 1"
  echo "# HELP upgrade_paused Whether a person has paused this host's upgrades."
  echo "# TYPE upgrade_paused gauge"
  echo "upgrade_paused $paused"
  echo "# HELP upgrade_reboot_waiting Whether an upgrade needs a reboot to take effect."
  echo "# TYPE upgrade_reboot_waiting gauge"
  echo "upgrade_reboot_waiting $waiting"
  # Left out until the host has recorded an upgrade
  if [ -n "$result" ]; then
    echo "# HELP upgrade_last_result The result of this host's last upgrade, one series per possible result."
    echo "# TYPE upgrade_last_result gauge"
    for r in success failed pending; do
      echo "upgrade_last_result{result=\"$r\"} $([ "$r" = "$result" ] && echo 1 || echo 0)"
    done
  fi
  if [ -n "$recorded_at" ]; then
    echo "# HELP upgrade_last_timestamp_seconds When this host's last upgrade was recorded."
    echo "# TYPE upgrade_last_timestamp_seconds gauge"
    echo "upgrade_last_timestamp_seconds $recorded_at"
  fi
} > "$prom.tmp"
# Moved into place, so node-exporter never reads half a file
mv "$prom.tmp" "$prom"
echo "Published revision $revision, target $target, paused $paused, result ${result:-none}, reboot waiting $waiting"

[ -n "${NODE_NAME:-}" ] || exit 0

# A null drops the annotation, so a cleared override or record doesn't linger on the Node
patch=$(jq -n \
  --arg revision "$revision" --arg target "$target" --arg reason "$reason" --argjson paused "$paused" \
  --arg result "$result" --arg recorded "$recorded" \
  '{metadata: {annotations: {
    "homelab/upgrade-revision": $revision,
    "homelab/upgrade-target": $target,
    "homelab/upgrade-paused": (if $paused == 1 then $reason else null end),
    "homelab/upgrade-result": (if $result != "" then $result else null end),
    "homelab/upgrade-recorded": (if $recorded != "" then $recorded else null end)
  }}}')
# A switch can restart k3s, so give the API up to five minutes to come back
for _ in $(seq 15); do
  if k3s kubectl patch node "$NODE_NAME" --type merge --request-timeout=10s -p "$patch" >/dev/null; then
    echo "Copied to Node $NODE_NAME"
    exit 0
  fi
  sleep 10
done
echo "Couldn't copy to Node $NODE_NAME"
exit 1
