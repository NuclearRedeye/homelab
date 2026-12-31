# KubePersistentVolumeFillingUp

## Meaning

A volume has under 20% free and, at its rate over the last 6 hours, will fill within 3 days (warning) or 1 day (critical). Both have held for an hour. The alert's `namespace` and `persistentvolumeclaim` labels say which claim. Claims with the `ReadOnlyMany` access mode and claims labelled `excluded_from_alerts: "true"` are skipped. Both are muted while [KubePersistentVolumeAlmostOutOfSpace](KubePersistentVolumeAlmostOutOfSpace.md) sends a critical for the same claim. Rule: [KubePersistentVolumeFillingUp.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubePersistentVolumeFillingUp.yaml).

## Impact

Nothing is down yet. Once the volume is full, writes fail: the service on it stops working and can corrupt its database. A critical means that could happen overnight.

## Diagnosis

Activate the dev shell first. `nix develop`. Define the `lin` helper from the [replicated storage](../replicated-storage.md#before-you-start) runbook. Take `<namespace>` and `<claim>` from the alert's labels.

1. See when it started filling faster. In Grafana, open the **Kubernetes / Persistent Volumes** dashboard and pick the claim. A bend in the line marks when something changed.

2. Find the pod, what takes the space and whether retention changed, using steps 2 to 4 of [KubePersistentVolumeAlmostOutOfSpace](KubePersistentVolumeAlmostOutOfSpace.md#diagnosis). Run `du` twice a few minutes apart; the directory that grows is the one being written.

3. Read the pod's logs for what it's writing using...

   ```sh
   kubectl -n <namespace> logs <pod> -c <container> --since=1h | tail -50
   ```

   A flood of the same line, or a debug log level, often explains it.

## Mitigation

1. **Something new is writing:** stop it first, such as a debug log level or a runaway import, then clean up.

2. **Too much kept:** lower the service's retention or delete old data through the service itself.

3. **Growth is real:** grow the claim, as in [KubePersistentVolumeAlmostOutOfSpace](KubePersistentVolumeAlmostOutOfSpace.md#mitigation).

4. **Fine to fill:** a cache that cleans up after itself can opt out with the label `excluded_from_alerts: "true"`, as in [KubePersistentVolumeAlmostOutOfSpace](KubePersistentVolumeAlmostOutOfSpace.md#mitigation). This also opts it out of that alert.

5. Check it's fixed: the line on the dashboard flattens. The alert resolves once the 6-hour trend no longer reaches full in time, which can take a few hours after the writing stops. Freeing space or growing the claim resolves it at once, but only once it has 20% free.
