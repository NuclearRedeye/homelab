# KubeNodeNotReady

## Meaning

A node that isn't cordoned has not been ready for 15 minutes: its kubelet has stopped reporting to the API server, or reports itself unhealthy. The alert's `node` label says which. If the whole host is down, `TargetDown` for its node-exporter fires instead and mutes this one, so this alert usually means the host is up but k3s on it isn't. In that case `TargetDown` for the node's `kubelet` and `apiserver` fires about 5 minutes earlier with the same `node`: same cause, so start here. Once this fires, it mutes those and any alert for a pod on the node, but not the host's own alerts, such as a full disk, which may be the cause. Cordoned nodes are skipped. Rule: [KubeNodeNotReady.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubeNodeNotReady.yaml).

## Impact

After 5 minutes not ready, Kubernetes evicts the node's pods. Deployment pods start again on the other nodes, so those services carry on with less spare capacity. StatefulSet pods, and pods with a volume attached there, stay `Terminating` until the node returns, so those services stay down; see [After Losing a Node](../replicated-storage.md#after-losing-a-node). Each node is also a k3s server holding an etcd member, so the cluster keeps quorum with one node down but not with two; see [k3s-etcd-recovery.md](../k3s-etcd-recovery.md).

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<node>` from the alert's `node` label.

1. See the node's conditions using...

   ```sh
   kubectl get nodes
   kubectl describe node <node>
   ```

   `Conditions` shows why: `Ready` `Unknown` with `Kubelet stopped posting node status` means k3s on it is down or can't reach the API server; `Ready` `False` gives the kubelet's own reason. Pressure conditions (`DiskPressure`, `MemoryPressure`, `PIDPressure`) name a full disk or memory.

2. Log in to the node, e.g. `ssh <node>`, and check k3s using...

   ```sh
   systemctl status k3s
   journalctl -u k3s --since -30min
   ```

   A failed or restarting unit names the cause in its log. Errors reaching `:6443` or etcd mean it can't talk to the other servers: check the network on the cluster VLAN.

3. Check the node's disk and memory using...

   ```sh
   df -h / /var/lib/rancher
   free -h
   ```

4. Check for a recent change, such as an automatic upgrade (each node's `system.autoUpgrade.dates`, twice a week) or a change under `nixos/`, using...

   ```sh
   journalctl -u nixos-upgrade --since -4d
   git log --oneline -10 -- nixos/
   ```

## Mitigation

1. Fix the cause found above:

   - **k3s failed:** restart it using `sudo systemctl restart k3s` on the node; if it fails again, read its log.
   - **Disk full:** free space. Garbage collection deletes old NixOS generations, so you can't roll back past them. E.g. `sudo nix-collect-garbage --delete-older-than 7d` and `sudo k3s crictl rmi --prune`.
   - **Bad upgrade or change:** roll back using `sudo nixos-rebuild switch --rollback`, then revert its commit.
   - **Network:** fix the link or the switch port, then check the node can reach the other servers on `:6443`.

2. If it can't be fixed soon and its stuck pods are needed, shut the host down and follow [After Losing a Node](../replicated-storage.md#after-losing-a-node) to move them. Only for a node that's really off: one still running could write to the same volumes.

3. If it can't be fixed soon, cordon the node so the alert stops and nothing is scheduled there, using `kubectl cordon <node>`. Uncordon it once fixed, using `kubectl uncordon <node>`.

4. Check it's fixed: `kubectl get nodes` should show the node `Ready`. The alert resolves at the next evaluation, and a resolved notice follows.
