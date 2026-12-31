# KubePersistentVolumeAlmostOutOfSpace

## Meaning

A volume's filesystem has had under 15% free (warning) or under 5% free (critical) for 5 minutes. The alert's `namespace` and `persistentvolumeclaim` labels say which claim. Claims with the `ReadOnlyMany` access mode and claims labelled `excluded_from_alerts: "true"` are skipped. Rule: [KubePersistentVolumeAlmostOutOfSpace.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubePersistentVolumeAlmostOutOfSpace.yaml).

## Impact

Nothing is down yet. Once the volume is full, writes fail: the service on it stops working and can corrupt its database. At under 5% free that can be hours away.

## Diagnosis

Activate the dev shell first. `nix develop`. Define the `lin` helper from the [replicated storage](../replicated-storage.md#before-you-start) runbook. Take `<namespace>` and `<claim>` from the alert's labels.

1. See how full it is and how fast it's filling. In Grafana, open the **Kubernetes / Persistent Volumes** dashboard and pick the claim. A steady climb means normal growth; a sudden jump means something new is writing.

2. Find the pod using it and its node using...

   ```sh
   kubectl -n <namespace> get pods -o wide
   kubectl -n <namespace> describe pvc <claim>
   ```

   `Used By` names the pod.

3. Find what takes the space using...

   ```sh
   kubectl -n <namespace> get pod <pod> -o jsonpath='{range .spec.containers[*]}{.name}: {.volumeMounts[*].mountPath}{"\n"}{end}'
   kubectl -n <namespace> exec <pod> -c <container> -- df -h <mount path>
   kubectl -n <namespace> exec <pod> -c <container> -- du -xh -d 1 <mount path>
   ```

   The first command lists each container's mounts; take `<container>` and `<mount path>` from the one holding the volume. `du` lists each top-level directory, hidden ones too, so the biggest stands out. Some images have no `du`; read the service's own storage stats instead.

4. Check whether its retention changed, often in a Renovate bump, using...

   ```sh
   grep -rl 'namespace: <namespace>' kubernetes/apps
   git log --oneline -10 -- kubernetes/apps/<app>
   ```

   The first command finds `<app>`, the directory under `kubernetes/apps/` that deploys to the namespace.

## Mitigation

1. **Growth outran the claim:** grow it. Both LINSTOR storage classes allow expansion online. A claim made by a HelmRelease or operator, such as the VictoriaMetrics ones, is sized in its values instead; **changing that may recreate its StatefulSet, so read the chart's notes first.**

   1. Check the thin pool has room using `lin storage-pool list`; see [LinstorStoragePoolAtCapacity](LinstorStoragePoolAtCapacity.md).
   2. Raise the claim's size in its manifest or values under `kubernetes/apps/<app>`, commit and push. Claims can't shrink, so grow in modest steps.
   3. Find `<kustomization>`, the Flux Kustomization whose path is `kubernetes/apps/<app>/...`, using `flux get kustomizations -A`. Run `flux reconcile kustomization <kustomization> --with-source`, then `kubectl -n <namespace> get pvc <claim>` shows the new capacity once the filesystem has grown.

2. **Too much kept:** lower the service's retention or delete old data through the service itself.

3. **Something new is writing:** stop it first, such as a debug log level or a runaway import, then clean up.

4. **Fine to fill:** a cache that cleans up after itself can opt out with the label `excluded_from_alerts: "true"` on its claim. Say why in a comment beside the label.

   - **A claim in a manifest:** add the label there, commit and push.
   - **A claim from a StatefulSet or chart:** template labels only reach new claims, so also label the existing one using `kubectl -n <namespace> label pvc <claim> excluded_from_alerts=true`.

   The alert resolves at the next evaluation once kube-state-metrics sees the label.

5. Check it's fixed: the claim has over 15% free, and the alert resolves within a few minutes.
