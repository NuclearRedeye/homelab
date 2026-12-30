---
status: accepted
---

# Hosts keep their upgrade overrides and record in local files

A person sometimes needs to pause a host's nightly upgrade from `main`, or point it at another branch or revision, and other systems need to see how its last upgrade went. We keep those overrides, and the host's record of its last upgrade, as files in `/var/lib/homelab/upgrade/` on each host, read by systemd; everything else is worked out live and copied one way to telemetry and, on the k3s nodes, their Node objects. Files outside the system generations survive the upgrades they control, work the same on every host, and don't need `main` or GitHub to be healthy.

## Considered Options

- **NixOS options:** rejected. A host reads them from the revision it runs, so a pause can't be lifted by the upgrade it blocks, and a branch target flips back to `main` each night.
- **A repo file read from `main`:** rejected. Pausing would need a merge and GitHub, which may be what's broken.
- **Node annotations:** rejected, as only the k3s nodes have them. They stay as a copy for the pool check.
- **Telemetry:** rejected, as upgrades would depend on the telemetry stack.
- **Masking `nixos-upgrade`:** rejected. `/etc/systemd` is read-only on NixOS, and a runtime mask is lost at reboot.
- **Reading the record from systemd or the journal:** rejected. A skipped run overwrites the unit's result, a reboot clears it, and the journal rotates.

## Consequences

- A host's overrides are on the host, not in git; check its status or telemetry.
- The files are for a person's runtime overrides only. Anything reproducible stays in Nix config.
- Renaming the files or changing their format needs a step on each host, or a paused host could unpause.
- A plain reboot isn't an upgrade; only a boot that completes a waiting upgrade updates the record.
