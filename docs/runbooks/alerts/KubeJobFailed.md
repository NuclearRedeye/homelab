# KubeJobFailed

## Meaning

A Job has been in the failed state for 15 minutes: its pods failed more times than its `backoffLimit` allows, or it ran past its `activeDeadlineSeconds`. The alert's `namespace` and `job_name` labels say which. It keeps firing until the failed Job is deleted. VolSync deletes its own backup and restore Jobs when they fail, so those don't raise it; `VolumeBackupOverdue` reports failed backups instead. Rule: [KubeJobFailed.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/KubeJobFailed.yaml).

## Impact

The work the Job does, such as a migration, a sync or a scheduled task, didn't happen. Nothing retries it unless a CronJob makes the next run.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<namespace>` and `<job>` from the alert's `namespace` and `job_name` labels.

1. See why it failed using...

   ```sh
   kubectl -n <namespace> describe job <job>
   ```

   `Conditions` at the bottom shows `Failed` with a reason: `BackoffLimitExceeded` means its pods kept failing, `DeadlineExceeded` means it ran too long. `Controlled By` names the CronJob that made it, if any.

2. Read its pods' logs using...

   ```sh
   kubectl -n <namespace> get pods -l job-name=<job>
   kubectl -n <namespace> logs <pod> --all-containers
   ```

   The last lines usually name the error. If its pods are already gone, look in Grafana's Explore with VictoriaLogs, using `kubernetes.pod_namespace:<namespace> kubernetes.pod_labels.job-name:<job>`.

3. Check for a recent change, often a Renovate bump, using...

   ```sh
   grep -rl 'namespace: <namespace>' kubernetes/apps
   git log --oneline -10 -- kubernetes/apps/<app>
   flux get helmreleases -A
   ```

   The first command finds `<app>`, the directory under `kubernetes/apps/` that deploys to the namespace.

## Mitigation

1. Fix the cause found above:

   - **Bad upgrade or change:** revert its commit and push, using `git revert <commit>`.
   - **Dependency down:** fix that first.
   - **Ran too long:** raise its `activeDeadlineSeconds`, or find why it's slow.

2. Delete the failed Job. Its pods and logs go with it, so read them first.

   ```sh
   kubectl -n <namespace> delete job <job>
   ```

   The alert resolves at the next evaluation, and a resolved notice follows.

3. Run the work again, if it's needed before the next scheduled run:

   - **From a CronJob:** `kubectl -n <namespace> create job <job>-manual --from=cronjob/<cronjob>`.
   - **From a HelmRelease hook:** `flux reconcile helmrelease -n <namespace> <release> --force`.
   - **From plain manifests:** `flux reconcile kustomization <kustomization> --with-source` recreates the Job.

4. Check it's fixed: `kubectl -n <namespace> get jobs` should show the new run `Complete`. If it fails again, the alert fires again after 15 minutes.
