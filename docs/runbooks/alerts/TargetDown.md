# TargetDown

## Meaning

One scrape target has failed every scrape for 10 minutes. The alert's `job` says what it is. Hosts and devices are named by `instance`; pods by `namespace` and `pod`, as their address changes. Pods and API servers also carry the `node` they run on. A daily scrape, such as the NAS's RAID and SMART one, shows as down for only about 2 minutes, so it can't fire this. Rule: [TargetDown.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/TargetDown.yaml).

## Impact

The target's metrics have stopped, so dashboards that read them go blank and alerts that read them can't fire. What it watches may still be fine. When the target is a host's node-exporter, the host's other alerts are muted: on the same `instance`, and on the same `node` for cluster nodes. So a dead host shows as this one alert.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<job>` and `<instance>` from the alert's labels.

1. Read the scrape error from vmagent using...

   ```sh
   kubectl get --raw "/api/v1/namespaces/victoria-metrics/services/vmagent-victoria-metrics:8429/proxy/api/v1/targets?state=active" \
     | jq '.data.activeTargets[] | select(.health != "up") | {job: .labels.job, instance: .labels.instance, pod: .labels.pod, scrapeUrl, lastError}'
   ```

   `lastError` says why: `connection refused` means nothing is listening; a timeout means the machine or pod isn't answering; a TLS or certificate error means mTLS failed; a 4xx or 5xx means the exporter answered but failed.

2. If `node` is set, check whether the whole node is down using...

   ```sh
   kubectl get nodes
   ```

   `NotReady` means the node is the problem, not the target. For a dead node, see [replicated-storage.md](../replicated-storage.md) for what happens to its volumes.

3. For a host's exporter (`node-exporter`, `smartctl`, `cadvisor`), log in to the host, e.g. `ssh <instance>`, and check its unit using...

   ```sh
   systemctl status prometheus-node-exporter prometheus-smartctl-exporter
   systemctl status cadvisor ghostunnel-server-cadvisor   # grimlock only
   journalctl -u prometheus-node-exporter --since -30min
   ```

   A failed or restarting unit names the cause in its log. If no answer over ssh either, the host is down: check its power and network. If a k3s node went down after its nightly upgrade, use the [k3s node rollback](../k3s-node-rollback.md) runbook.

4. For a pod, check it using...

   ```sh
   kubectl -n <namespace> get pod <pod> -o wide
   kubectl -n <namespace> describe pod <pod>
   kubectl -n <namespace> logs <pod> --all-containers --since=30m
   ```

   Not `Running` and ready, or events at the bottom of `describe`, usually say why. If the pod is `Terminating` on a `NotReady` node, see step 2.

5. For `snmp` (the router, the NAS), check snmp-exporter and then the device using...

   ```sh
   kubectl -n snmp-exporter get pods
   kubectl -n snmp-exporter logs deploy/snmp-exporter --since=30m
   ```

   If snmp-exporter is fine, the device isn't answering SNMP: check it's up, and that SNMP is still on after any firmware update.

6. For `vmhub` (the Superhub), check virgin-media-hub-exporter and then its log using...

   ```sh
   kubectl -n virgin-media-hub-exporter get pods
   kubectl -n virgin-media-hub-exporter logs deploy/virgin-media-hub-exporter --since=30m
   ```

   No pod `Running` and ready means the exporter is the problem, not the hub: see step 4. Otherwise each `scrape failed` line gives a reason. `fetch` means the hub didn't answer: check it's up, and that the router still lets the nodes reach it. `decode`, `shape` or `value` mean its reply has changed, most likely after a firmware update.

7. For `apiserver`, the node's k3s is down or unreachable; step 2 and `systemctl status k3s` on the node show which.

## Mitigation

1. Fix the cause found above:

   - **Host down:** bring it back; nothing else is needed once it's up.
   - **Exporter unit failed:** restart it using `sudo systemctl restart <unit>` on the host; if it fails again, read its log and check for a recent change under `nixos/`.
   - **Certificate error:** reissue the host's telemetry certificate using `scripts/telemetry-cert.sh`.
   - **Pod not running:** follow the pod's own alert (`KubePodNotReady`, `KubePodCrashLooping`) if it has one; otherwise fix the cause from its events and logs.
   - **Device not answering SNMP:** turn SNMP back on, or restore its settings.
   - **Hub not answering (`fetch`):** restart the hub if it's up but its status page doesn't load; if the page loads from the LAN, restore the router rule that lets the nodes reach it.
   - **Hub reply changed (`decode`, `shape`, `value`):** raise an issue on NuclearRedeye/virgin-media-hub-exporter with the log line, then bump the image digest here once it's fixed.

2. Check it's fixed: step 1 above should no longer list the target. The alert resolves at the next evaluation once a scrape succeeds, and a resolved notice follows.
