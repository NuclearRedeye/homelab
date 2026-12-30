# Upgrade requirements

How hosts defined in this repo stay on `main`: how often their inputs are updated, and how each host upgrades, reboots and recovers. Services and devices are out of scope. Terms such as window, pool and rollout are in the [glossary](../glossary.md#upgrades).

## UPG-001 Follow main
The upgrade system shall upgrade a host only to revisions of `main`, unless a person has set that host, on the host itself, to follow another branch or revision.
- Verify: push a change to a branch; no host runs it unless deployed by hand or set to follow that branch. Set one host to follow the branch; at its next window it upgrades to it, and no other host does.
- Status: proposed

## UPG-002 Inputs kept current
The update system shall update every input that host configuration takes from outside this repo at least every 7 days, unless that input is held back by hand.
- Verify: every input in `flake.lock` was updated in the last 7 days, or is held back in the repo.
- Status: proposed

## UPG-003 Change in effect on every host
The upgrade system shall have every change merged to `main` in effect on every host within 7 days.
- Verify: merge a kernel update and a config change; within 7 days every host runs the new kernel and the new config, with no manual step.
- Status: proposed

## UPG-004 Drift returns
If a host drifts, then the upgrade system shall return it to the revision its rollout gives it, or to its target's latest revision if a person has set one on it, at its next window, unless it's paused.
- Verify: deploy a branch to a host by hand; the other hosts still upgrade, and its next window takes it back. Set the host to follow that branch instead; its next window keeps it there.
- Status: proposed

## UPG-005 Windows
The upgrade system shall start a host's upgrade only within one of its windows.
- Verify: every upgrade start in the last 30 days of each host's journal falls inside one of its windows.
- Status: proposed

## UPG-006 One member at a time
The upgrade system shall not upgrade two members of a pool at the same time.
- Verify: compare the windows of each pool's members; none overlap.
- Status: proposed

## UPG-007 Healthy pool
While any member of a pool fails its pool's health check, the upgrade system shall not start an upgrade on the other members.
- Verify: for the k3s nodes, make one node not `Ready`, then a replica not `UpToDate`; each time, the other nodes' windows pass with no upgrade or reboot, and their journals say why.
- Status: proposed

## UPG-008 Rollout order
Where a host has hosts ahead of it in its rollout, the upgrade system shall upgrade it only to the revision run by the most recently upgraded of them, once that host's upgrade has succeeded.
- Verify: merge a change; a host later in the rollout doesn't take it until a host ahead of it has upgraded to it successfully.
- Status: proposed

## UPG-009 Halt on failure
While a host's last upgrade hasn't succeeded, and the host isn't paused and follows `main`, the upgrade system shall not upgrade the other hosts in its rollout.
- Verify: make one host's upgrade fail while it stays up; no other host in its rollout upgrades, and each says why. Pause the failed host, or set it to follow a branch; the others carry on. Undo that and merge a fix; the failed host takes it, then the others carry on. Leave a host's upgrade waiting for its reboot; no other host in its rollout upgrades until it has booted.
- Status: proposed

## UPG-010 Reboot only when needed
The upgrade system shall reboot a host after an upgrade only when the upgrade changes something that takes effect only at boot, such as the kernel, initrd or kernel modules.
- Verify: an upgrade that changes only a service's config leaves the host's uptime unbroken.
- Status: proposed

## UPG-011 Pause
While a host, its pool or every host is paused, the upgrade system shall not upgrade or reboot that host.
- Verify: pause one host, then its pool, then every host; each time, the paused hosts' windows pass with no upgrade or reboot, and the rest still upgrade.
- Status: proposed

## UPG-012 Failure alert
If a host's upgrade fails, then the upgrade system shall raise an alert.
- Verify: make a service fail on switch; an alert is raised. Keep a host down after its reboot; an alert is raised.
- Status: proposed

## UPG-013 Behind main alert
If a host breaks UPG-003, then the upgrade system shall raise an alert, whatever the reason.
- Verify: pause a host for more than 7 days after a merge; an alert is raised.
- Status: proposed

## UPG-014 Status
The upgrade system shall show, for each host, its running revision, the time and result of its last upgrade, whether it's paused and whether a reboot is waiting.
- Verify: the status shows all of these for every host.
- Status: proposed

## UPG-015 Manual rollback
The upgrade system shall let a person return any host to an earlier revision, whether or not the host boots.
- Verify: return a host that boots and one that doesn't to an earlier revision; each ends on it.
- Status: proposed

## UPG-016 Automatic rollback
If a host's upgrade fails, then the upgrade system should return the host to the revision it last upgraded to successfully.
- Verify: make a service fail on switch; the host ends on its previous revision with no manual step.
- Status: proposed
