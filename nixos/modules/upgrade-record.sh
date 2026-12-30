# Keeps this host's record of its last upgrade in $UPGRADE_DIR/last; see docs/adr/0008-host-upgrade-state-in-local-files.md
# "upgrade" runs as nixos-upgrade's ExecStopPost; "boot" runs once the boot has settled.

last=$UPGRADE_DIR/last

record() {
  # Written whole, then moved, so a reader never sees half a record.
  # Beside the folder, not in it, so the status path unit sees one change rather than two.
  printf 'RESULT=%s\nRECORDED=%s\n' "$1" "$(date -u +%FT%TZ)" > "$UPGRADE_DIR.last.tmp"
  mv "$UPGRADE_DIR.last.tmp" "$last"
  echo "Recorded $1"
}

newest_is_live() { [ "$(readlink -f /run/current-system)" = "$(readlink -f /nix/var/nix/profiles/system)" ]; }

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
        # The unit still fails, so it's seen, but no upgrade was tried, so the pool needn't halt
        if [ -e "$CHECK_BROKEN_FILE" ]; then
          echo "Pool check broke; keeping the last record"
          exit 0
        fi
        record failed
        exit
        ;;
    esac

    # A reboot, or a run outside the reboot window, leaves the new generation for the next boot
    if newest_is_live; then
      record success
    else
      record pending
    fi
    ;;
  boot)
    # A plain reboot isn't an upgrade, so only a boot that applies a waiting one changes the record
    if ! grep -qx 'RESULT=pending' "$last" 2>/dev/null; then
      echo "No upgrade waiting for this boot; keeping the last record"
      exit 0
    fi
    # Usually a person picking an older generation because the waiting one broke
    if ! newest_is_live; then
      echo "Booted a different generation from the one waiting"
      record failed
      exit
    fi

    failed=$(systemctl list-units --failed --plain --no-legend | cut -d ' ' -f 1 | paste -sd ' ' -)
    if [ -n "$failed" ]; then
      echo "Units failed during boot: $failed"
      record failed
    else
      record success
    fi
    ;;
  *)
    echo "Usage: upgrade-record upgrade|boot" >&2
    exit 2
    ;;
esac
