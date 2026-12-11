# PushoverDeliveryFailed

## Meaning

Alertmanager failed to deliver at least one notification to Pushover in the last 10 minutes, after its own retries. The notification hasn't arrived; Alertmanager tries again every 5 minutes until Pushover works, so this keeps firing through a lasting outage.

This alert is sent by email only, as Pushover is what failed. Rule: [PushoverDeliveryFailed.yaml](../../../kubernetes/apps/victoria-metrics/config/alerts/PushoverDeliveryFailed.yaml).

## Impact

Every other alert goes to Pushover, so while this fires, alerts may be firing that never reached you. Critical alerts also go by email, so warnings are the ones most likely missed.

## Diagnosis

Activate the dev shell first. `nix develop`.

1. See what's firing that Pushover may have dropped, in Alertmanager's UI at `https://alertmanager.<domain>`, where `<domain>` is `CYBERTRON_DOMAIN` in `kubernetes/settings/app/settings.sops.yaml`.

2. Find why delivery failed in Alertmanager's logs using...

   ```sh
   kubectl -n victoria-metrics logs -l app.kubernetes.io/name=vmalertmanager --all-containers --since 1h \
     | grep -i pushover
   ```

   The error includes Pushover's HTTP status:

   - `400` naming the token or user: the key is wrong, or was revoked or reset.
   - `429`: the app's monthly message limit is used up.
   - `5xx`, or a timeout: Pushover is having problems. Check [status.pushover.net](https://status.pushover.net).
   - A DNS or connection error: the cluster can't reach `api.pushover.net`.

3. Optional: check it's still failing, as this alert stays firing for 10 minutes after the last failure. In Grafana's Explore, `alertmanager_notifications_failed_total{integration="pushover"}` goes up every 5 minutes while it is, and stays flat once fixed.

## Mitigation

1. Until Pushover works, check Alertmanager's UI for firing alerts by hand.

2. Fix the cause found above:

   - **Wrong or revoked key:** get the current user key and app token from Pushover's dashboard, then update them using...

     ```sh
     sops kubernetes/apps/victoria-metrics/app/alertmanager-delivery.sops.yaml
     ```

     Commit and push. Once Flux applies it, Alertmanager reads the new keys within a couple of minutes, so don't restart it: it has no storage, and a restart loses every silence.

   - **Message limit:** find what's sending so many, usually one alert flapping or repeating too often, and fix or silence it. The limit resets at the start of the month.
   - **Pushover outage:** wait for it to recover. Nothing to change.
   - **Network:** check the cluster's DNS and outbound HTTPS from a pod, and the router's firewall.

3. The alert resolves by itself 10 minutes after the last failure. No email is sent when it does, so check Alertmanager's UI to see it go.
