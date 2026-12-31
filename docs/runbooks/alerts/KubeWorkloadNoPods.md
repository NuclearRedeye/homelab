# KubeWorkloadNoPods

## Meaning

A Deployment, StatefulSet or DaemonSet that wants pods has had none at all for 3 minutes. The alert's `namespace` and `deployment`, `statefulset` or `daemonset` label say which. Its controller is failing to create them, usually because admission rejects them; with `Recreate` or a StatefulSet, the old pod went first, so nothing is left. Pods that exist but fail are left to `KubePodNotReady` and `KubePodCrashLooping`, and pods on a dead node to `KubeNodeNotReady`. A workload scaled to zero, as when suspended, never fires it. Rule: [KubeWorkloadNoPods.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubeWorkloadNoPods.yaml).

## Impact

The service is down: nothing is serving its traffic. A public site behind it gets Traefik's `503`.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<namespace>` from the alert.

1. Find why no pods are created, using...

   ```sh
   kubectl -n <namespace> get events --sort-by=.lastTimestamp
   ```

   Look for `FailedCreate` on the ReplicaSet, StatefulSet or DaemonSet.

   - `violates PodSecurity`: the pod spec breaks the namespace's Pod Security level, often after a chart bump.
   - `forbidden` or `denied the request`: another admission check or a quota refused it.
   - `serviceaccount … not found`: something the pod needs is missing.

2. Check for a recent change, often a Renovate bump, using...

   ```sh
   git log --oneline -10 -- kubernetes/apps/<app>
   flux get helmreleases -A
   flux get kustomizations -A
   ```

   `<app>` is the directory under `kubernetes/apps/` that deploys the namespace, usually named after it.

## Mitigation

1. Optional: if it'll take a while to fix, silence the alert in Alertmanager's UI, or suspend the service as the [service suspension](../k3s-service-suspension.md) runbook describes.

2. Fix the cause found above:

   - **Bad upgrade or change:** revert its commit and push, using `git revert <commit>`. Flux rolls the service back.
   - **Admission refuses the pod:** fix the pod spec, such as its `securityContext`, or add what it's missing.

3. If the fix was outside the pod spec, such as a quota or a webhook, the controller may wait up to 16 minutes before retrying. Run `kubectl -n <namespace> rollout restart deployment/<name>` (or `statefulset/`, `daemonset/`) to make it retry now.

4. Check it's fixed: `kubectl -n <namespace> get pods` should list the workload's pods again. The alert resolves at the next evaluation, and a resolved notice follows. If the pods then fail to become ready, `KubePodNotReady` takes over.
