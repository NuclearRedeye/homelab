# RecordingRulesError

## Meaning

A recording rule's query has kept failing to evaluate for 5 minutes: every 5-minute window in that time saw an error. The alert's `recording` and `group` labels say which. Many rules failing at once usually means vmalert's datasource, the internal VMAuth in front of VictoriaMetrics and VictoriaLogs, is broken rather than the rules. If the datasource is fully down this alert can't fire either, as its own query fails; that's [#280](https://github.com/NuclearRedeye/homelab/issues/280). Rule: [RecordingRulesError.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/RecordingRulesError.yaml).

## Impact

The series the rule records has gaps from when it started failing. Dashboard panels that read it go blank, and alerts that read it can't see their problem. Most are the chart's `k8s.rules` and `node.rules` series behind the Kubernetes and node dashboards. The raw metrics underneath are still collected.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<recording>` and `<group>` from the alert's `recording` and `group` labels.

1. Read the rule's last error from vmalert using...

   ```sh
   kubectl get --raw /api/v1/namespaces/victoria-metrics/services/vmalert-victoria-metrics:8080/proxy/api/v1/rules \
     | jq '.data.groups[].rules[] | select(.type=="recording" and .group_name=="<group>" and .name=="<recording>") | {group_name, file, lastError, query}'
   ```

   Some names are recorded by more than one rule, so look for the one with a `lastError`. A syntax error or unknown function points at the rule; a timeout, connection refused or 4xx/5xx points at the datasource.

2. See how many rules are failing using...

   ```sh
   kubectl get --raw /api/v1/namespaces/victoria-metrics/services/vmalert-victoria-metrics:8080/proxy/api/v1/rules \
     | jq -r '.data.groups[].rules[] | select(.lastError != "") | "\(.type) \(.datasourceType) \(.group_name) \(.name)"'
   ```

   Most or all, alerting rules included, means the datasource: go to step 4. Only `vlogs` rules means VictoriaLogs: check `vlsingle` in step 4. One or a few of mixed types means the rules themselves.

3. For one rule, check for a recent change to it using...

   ```sh
   git log --oneline -10 -- kubernetes/apps/victoria-metrics
   ```

   Recording rules come from the chart's defaults in `app/release.yaml`, often bumped by Renovate. A rule that errors after a bump may read a metric or label that changed.

4. For the datasource, check VMAuth and the stores behind it using...

   ```sh
   kubectl -n victoria-metrics get pods
   kubectl -n victoria-metrics logs deploy/vmalert-victoria-metrics -c vmalert --since=30m | grep -i error
   kubectl -n victoria-metrics logs deploy/vmauth-victoria-metrics-internal --since=30m
   ```

   vmalert queries through `vmauth-victoria-metrics-internal`. A pod not running, or VMAuth refusing requests, explains every rule failing at once. `AlertingRulesError` fires alongside for the same cause.

## Mitigation

1. Fix the cause found above:

   - **Bad upstream rule:** switch it off under `defaultRules.groups` in `app/release.yaml`, as done for `node:node_num_cpu:sum`, if nothing reads it. If a dashboard does, revert the bump using `git revert <commit>`, and raise an issue so the next Renovate update for that version isn't merged until it's fixed.
   - **Datasource:** fix VMAuth or the store behind it first; revert the change that broke it if there was one.

2. Check it's fixed: step 2 above should list nothing. The alert resolves once a 5-minute window passes without errors, and a resolved notice follows. The gap in the recorded series stays; recording rules don't backfill.
