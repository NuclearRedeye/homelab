---
status: accepted
---

# Hosts keep their upgrade overrides and record in local files

Each host upgrades itself nightly from `main`; a person sometimes needs to pause one or set its target to another branch or revision, and other systems need to see its upgrade status. We chose to keep those overrides, and the host's own record of its last upgrade, as files under `/var/lib/homelab/upgrade/` on each host, read by systemd itself, with everything else worked out live on the host and copied one way to telemetry and, on the k3s nodes, their Node objects. Overrides have to sit beside the system generations rather than in them, or acting on one replaces the config that holds it; a local file also works the same on every host, and still works when `main` is bad or GitHub is down.

## Considered Options

- **NixOS options in the repo:** rejected. A host reads them from the revision it runs, so a pause can't be lifted by the upgrade it blocks, and following a branch flips between the branch and `main` each night.
- **A file in the repo, always read from `main`'s tip:** avoids that loop, but pausing then needs a merge and GitHub, which may be what's broken. Using it alongside host files means two sources and a rule for which wins.
- **k3s Node annotations as the source of truth:** rejected, as only the k3s nodes have them. They stay as a copy, for the pool check.
- **Telemetry as the channel between hosts:** rejected, as it would make upgrades depend on the telemetry stack.
- **Masking `nixos-upgrade`, as for Pi-hole suspension:** rejected. `/etc/systemd` is read-only on NixOS, so a lasting mask needs a merge and a deploy, and a mask set by hand is gone at the next reboot.
- **Working the record out from systemd or the journal:** rejected. A skipped run overwrites the unit's result and a reboot clears it; the journal rotates and doesn't tie an upgrade to the boot that completes it.

## Consequences

- What a host is set to do is on the host, not in git. Status and telemetry are where to look.
- These files are for a person's runtime overrides only. Anything that should be reproducible stays in Nix config.
- Changing the files' names or format is delivered by the system that reads them, so it needs a step on each host, or a paused host could unpause.
- Only a boot that completes an upgrade waiting for it updates the record; a plain reboot doesn't count as an upgrade.
