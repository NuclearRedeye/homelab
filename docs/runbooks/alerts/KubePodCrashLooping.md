# KubePodCrashLooping

## Meaning

A container, or an init container, has restarted 3 or more times in the last hour, for 15 minutes: it keeps exiting or being killed. Between fast restarts it shows `CrashLoopBackOff`, as the kubelet waits longer each time, up to 5 minutes; a container that runs for a while before each crash may show `Running`. The alert's `namespace`, `pod` and `container` labels say which. Rule: [KubePodCrashLooping.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubePodCrashLooping.yaml).

## Impact

The service that container belongs to is down or degraded. With one replica, which is most services here, it's down.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<namespace>`, `<pod>` and `<container>` from the alert.

1. See how the last run ended using...

   ```sh
   kubectl -n <namespace> describe pod <pod>
   ```

   Under the container, `Last State: Terminated` gives the `Reason` and `Exit Code`, and `Events` at the bottom shows probe failures or mount errors.

   - `OOMKilled`, exit code `137`: it ran out of memory. `KubeContainerOOMKilled` mutes this alert while it fires, so see its [runbook](KubeContainerOOMKilled.md).
   - `Error` with a non-zero exit code: the app failed. Its logs say why.
   - `Liveness probe failed` events: the kubelet is killing it, either because the app is stuck or the probe is too strict.

2. Read the logs from the run that crashed using...

   ```sh
   kubectl -n <namespace> logs <pod> -c <container> --previous
   ```

   The last lines usually name the cause: a bad config value, a missing file, or a database or volume it can't reach.

3. Check for a recent change, often a Renovate bump, using...

   ```sh
   git log --oneline -10 -- kubernetes/apps/<app>
   flux get helmreleases -A
   ```

   A crash loop that started just after a merge points at that change.

## Mitigation

1. Optional: if it'll take a while to fix, silence the alert in Alertmanager's UI, or stop the service briefly as the [service suspension](../k3s-service-suspension.md#when-not-to-use) runbook describes.

2. Fix the cause found above:

   - **Bad upgrade or change:** revert its commit and push, using `git revert <commit>`. Flux rolls the service back.
   - **Out of memory:** raise the container's memory limit in its manifests or HelmRelease values, then commit and push.
   - **Bad config:** fix it in the repo, or in its `*.sops.yaml` secret using `sops <file>`, then commit and push.
   - **Dependency down:** fix that first; the container recovers once it's back. Its own alerts may already be firing.
   - **Liveness probe too strict:** loosen its `initialDelaySeconds`, `periodSeconds` or `failureThreshold`.

3. Check it's fixed: `kubectl -n <namespace> get pod <pod>` should show `Running`, with `RESTARTS` no longer going up. The alert resolves once fewer than 3 restarts fall in the last hour, so up to an hour after the last one, and a resolved notice follows. Replacing the pod, such as by a rollout, resolves it straight away.
