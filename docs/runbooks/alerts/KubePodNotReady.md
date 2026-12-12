# KubePodNotReady

## Meaning

A pod has not been ready for 15 minutes: stuck `Pending` or `Unknown`, or running but failing its readiness check. The alert's `namespace`, `pod` and `node` labels say which; `node` is missing if it was never scheduled. Pods with a container, or init container, restarted 3 or more times in the last hour raise `KubePodCrashLooping` instead, so after a crash loop that alert covers the pod for up to an hour, even if it then stays not ready for another reason. Job pods are skipped. Rule: [KubePodNotReady.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubePodNotReady.yaml).

## Impact

The pod gets no traffic. With one replica, which is most services here, the service is down; during a rollout, the old pod may still be serving.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<namespace>` and `<pod>` from the alert.

1. See its status and events using...

   ```sh
   kubectl -n <namespace> describe pod <pod>
   ```

   `Status`, `Conditions` and the `Events` at the bottom usually name the cause.

   - `Pending` with `FailedScheduling`: no node can take it, from too little CPU or memory, a node selector or taint, or a volume that can't attach.
   - `Pending` with `ContainerCreating` and `FailedMount` or `FailedAttachVolume`: its volume isn't ready. Check the storage, as the [replicated storage](../replicated-storage.md) runbook describes.
   - `Pending` with `ImagePullBackOff` or `ErrImagePull`: the image tag is wrong, or the registry is down or rate limiting.
   - `Init:Error`: an init container failed. Read its logs with `kubectl -n <namespace> logs <pod> -c <init container> --previous`. If it keeps restarting, `KubePodCrashLooping` takes over.
   - `Running` with `Readiness probe failed`: the app is up but not serving, often waiting on a dependency.
   - `Running` with no probe failures, `Unknown`, or `Terminating`, and many pods on the same `node` alerting at once: the node has stopped reporting. Check with `kubectl get nodes`; the node shows `NotReady`, and its own alerts should be firing.

2. For a failing readiness probe, read the logs using...

   ```sh
   kubectl -n <namespace> logs <pod> --all-containers
   ```

3. Check for a recent change, often a Renovate bump, using...

   ```sh
   git log --oneline -10 -- kubernetes/apps/<app>
   flux get helmreleases -A
   ```

## Mitigation

1. Optional: if it'll take a while to fix, silence the alert in Alertmanager's UI, or stop the service briefly as the [service suspension](../k3s-service-suspension.md#when-not-to-use) runbook describes.

2. Fix the cause found above:

   - **Bad upgrade or change:** revert its commit and push, using `git revert <commit>`. Flux rolls the service back.
   - **Not enough room:** lower the pod's requests, or free room on a node.
   - **Volume or image:** fix the storage or the image tag; the pod starts once it can.
   - **Dependency down:** fix that first; the pod becomes ready once it's back.
   - **Readiness probe too strict:** loosen its `initialDelaySeconds`, `periodSeconds` or `failureThreshold`.
   - **Node gone:** bring the node back, or delete the pod so it's rescheduled elsewhere.

3. Check it's fixed: `kubectl -n <namespace> get pod <pod>` should show every container ready, such as `1/1`. The alert resolves at the next evaluation, and a resolved notice follows.
