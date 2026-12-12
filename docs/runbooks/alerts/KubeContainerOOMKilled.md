# KubeContainerOOMKilled

## Meaning

A container, or an init container, was killed by the kernel's OOM killer in the last hour, either at its memory limit or because its node ran out of memory. The alert's `namespace`, `pod`, `container` and `node` labels say which. While it fires, `KubePodCrashLooping` for the same container is muted, as this names the cause. Rule: [KubeContainerOOMKilled.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubeContainerOOMKilled.yaml).

## Impact

The container restarted, losing anything in memory and dropping its connections. A one-off kill is usually brief; repeated kills keep the service down.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<namespace>`, `<pod>` and `<container>` from the alert.

1. Confirm the kill and see the limit using...

   ```sh
   kubectl -n <namespace> describe pod <pod>
   ```

   Under the container, `Last State: Terminated` shows `Reason: OOMKilled` and `Exit Code: 137`, and `Limits` shows its `memory`. `RESTARTS` going up means it keeps being killed.

2. See how its memory grew in Grafana's Kubernetes / Views / Pods dashboard, for that pod.

   - Climbing steadily to the limit: a leak, or a limit that's too low for normal use.
   - A sudden spike: a heavy request, job or import.
   - Well under its limit: the node ran out of memory instead. Check the node's memory on Kubernetes / Views / Nodes.

3. Read the logs from the run that was killed using...

   ```sh
   kubectl -n <namespace> logs <pod> -c <container> --previous
   ```

   The last lines may show what it was doing.

## Mitigation

1. Optional: if it'll take a while to fix, silence the alert in Alertmanager's UI.

2. Fix the cause found above:

   - **Limit too low for normal use:** raise the container's memory limit, and its request to match, in its manifests or HelmRelease values, then commit and push.
   - **Leak or spike after an upgrade:** revert its commit and push, using `git revert <commit>`. Flux rolls the service back.
   - **Node out of memory:** find what's using the node's memory, and lower its limits or move it.

3. Check it's fixed: `kubectl -n <namespace> get pods` should show the service's pod, which has a new name if a fix rolled it out, with `RESTARTS` no longer going up. The alert resolves an hour after the last kill, or straight away if the pod was replaced, and a resolved notice follows.
