# AlertingRulesError

## Meaning

An alerting rule's query has kept failing to evaluate for 5 minutes: every 5-minute window in that time saw an error. The alert's `rule` and `group` labels say which. Many rules failing at once usually means vmalert's datasource, the internal VMAuth in front of VictoriaMetrics and VictoriaLogs, is broken rather than the rules. If the datasource is fully down this alert can't fire either, as its own query fails; that's [#280](https://github.com/NuclearRedeye/homelab/issues/280). Rule: [AlertingRulesError.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/AlertingRulesError.yaml).

## Impact

The failing rule can't fire, so the problem it watches goes unwatched until it's fixed. Nothing else is down yet.

## Diagnosis

Activate the dev shell first. `nix develop`. Take `<rule>` from the alert's `rule` label.

1. Read the rule's last error from vmalert using...

   ```sh
   kubectl get --raw /api/v1/namespaces/victoria-metrics/services/vmalert-victoria-metrics:8080/proxy/api/v1/rules \
     | jq '.data.groups[].rules[] | select(.name=="<rule>") | {group_name, file, lastError, query}'
   ```

   `lastError` names the problem: a syntax error or unknown function points at the rule; a timeout, connection refused or 4xx/5xx points at the datasource.

2. See how many rules are failing using...

   ```sh
   kubectl get --raw /api/v1/namespaces/victoria-metrics/services/vmalert-victoria-metrics:8080/proxy/api/v1/rules \
     | jq -r '.data.groups[].rules[] | select(.lastError != "") | "\(.datasourceType) \(.group_name) \(.name)"'
   ```

   Most or all means the datasource: go to step 4. Only `vlogs` rules means VictoriaLogs: check `vlsingle` in step 4. One or a few of mixed types means the rules themselves.

3. For one rule, check for a recent change to it using...

   ```sh
   git log --oneline -10 -- kubernetes/apps/victoria-metrics
   ```

   Rules in `config/alerts/` are ours. Others come from the chart's defaults in `app/release.yaml`, often bumped by Renovate.

4. For the datasource, check VMAuth and the stores behind it using...

   ```sh
   kubectl -n victoria-metrics get pods
   kubectl -n victoria-metrics logs deploy/vmalert-victoria-metrics -c vmalert --since=30m | grep -i error
   kubectl -n victoria-metrics logs deploy/vmauth-victoria-metrics-internal --since=30m
   ```

   vmalert queries through `vmauth-victoria-metrics-internal`. A pod not running, or VMAuth refusing requests, explains every rule failing at once.

## Mitigation

1. Fix the cause found above:

   - **Bad rule:** fix its query in `config/alerts/<rule>.yaml`, or revert its commit using `git revert <commit>`. Run `nix develop -c scripts/test-alerts.sh` before pushing.
   - **Bad upstream rule:** switch it off under `defaultRules.groups` in `app/release.yaml`, and raise an issue to replace it if it's worth keeping.
   - **Datasource:** fix VMAuth or the store behind it first; revert the change that broke it if there was one.

2. Check it's fixed: step 2 above should list nothing. The alert resolves once a 5-minute window passes without errors, and a resolved notice follows.
