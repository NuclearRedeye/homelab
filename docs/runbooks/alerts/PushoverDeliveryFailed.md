# PushoverDeliveryFailed

## Meaning

Alertmanager gave up delivering at least one notification to Pushover in the last 10 minutes, after its own retries. The notification is lost: Alertmanager doesn't resend it until the alert's next repeat.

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

   - `400` or `401` mentioning the token or user: the key is wrong, or was revoked or reset.
   - `429`: the app's monthly message limit is used up.
   - `5xx`, or a timeout: Pushover is having problems. Check [status.pushover.net](https://status.pushover.net).
   - A DNS or connection error: the cluster can't reach `api.pushover.net`.

3. Optional: check it's still failing, as this alert stays firing for 10 minutes after the last failure. In Grafana's Explore, `increase(alertmanager_notifications_failed_total{integration="pushover"}[10m])` should be rising if it is.

## Mitigation

1. Until Pushover works, check Alertmanager's UI for firing alerts by hand.

2. Fix the cause found above:

   - **Wrong or revoked key:** get the current user key and app token from Pushover's dashboard, then update them using...

     ```sh
     sops kubernetes/apps/victoria-metrics/app/alertmanager-delivery.sops.yaml
     ```

     Commit and push, then restart Alertmanager so it reads the new keys. It's down for a few seconds, and keeps its silences.

     ```sh
     kubectl -n victoria-metrics delete pod -l app.kubernetes.io/name=vmalertmanager
     ```

   - **Message limit:** find what's sending so many, usually one alert flapping or repeating too often, and fix or silence it. The limit resets at the start of the month.
   - **Pushover outage:** wait for it to recover. Nothing to change.
   - **Network:** check the cluster's DNS and outbound HTTPS from a pod, and the router's firewall.

3. The alert resolves by itself 10 minutes after the last failure.
