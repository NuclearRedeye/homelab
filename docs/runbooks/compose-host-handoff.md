# Compose Host Hand-off

Moving a public host from the Compose host to the cluster, and back. The Compose host stays the front door: it passes the host's TLS through untouched, with PROXY protocol carrying the client's IP, and the cluster serves its own certificate. LAN clients skip the Compose host and go straight to the cluster.

## When to Use

- A service on the Compose host now runs in the cluster, and its hostname should move with it.
- A moved host needs to go back to the Compose host.

## When Not to Use

- You're moving the service's data, such as a database or volumes. Do that first; it's specific to each service.
- The router forwards ports 80 and 443 to the cluster, not the Compose host. Hosts then reach the cluster without a hand-off.

## Before You Start

- The service runs in the cluster and answers on its hostname from the LAN, with the cluster's certificate:

  ```sh
  curl -sS --resolve <host>:443:<TRAEFIK_IP> https://<host>/ -o /dev/null -w '%{http_code}\n'
  ```

  An apex host needs its listener first; see [Serve a Domain's Apex](homelab-domains.md#serve-a-domains-apex).
- You need the Compose host's private config repo, sudo on the Compose host, and the router's CLI.
- Real hostnames are fine in commands, but never write them into this repo, an issue or a PR.

## Steps

### Move

1. In the private repo, add the host to the rule in `core/traefik/dynamic/cluster.yaml`, joining hosts with `||`:

   ```yaml
   rule: HostSNI(`<host>`) || HostSNI(`<other host>`)
   ```

2. Commit it, then on the Compose host pull and run `./manage.sh init` in `core/traefik`. It installs the changed file, keeping the old one as `.bak`, and Traefik reloads it by itself.

   Nothing moves yet. Traefik 2.11 gives the host's own Compose router precedence over the passthrough.
3. In the service's directory on the Compose host, take it down. Outside traffic reaches the cluster within seconds.

   ```sh
   sudo docker compose down
   ```

4. Point LAN DNS at the cluster. On the router:

   ```sh
   configure
   set service dns forwarding options host-record=<host>,<TRAEFIK_IP>
   commit; save; exit
   ```

   List several names in one record as `host-record=<host>,<other host>,<TRAEFIK_IP>`. Don't use `address=/<host>/`: it also matches every name under the host. Add the same line to the router's config repo. LAN clients move once their cached answers expire, within a few minutes.

### Roll Back

1. In the service's directory on the Compose host, bring it back up. Its router takes precedence again, so outside traffic is back on it within seconds.

   ```sh
   sudo docker compose up -d
   ```

2. On the router, delete the record, then `commit; save; exit`. LAN clients move back once their cached answers expire.

   ```sh
   configure
   delete service dns forwarding options host-record=<host>,<TRAEFIK_IP>
   ```

3. Remove the host from the rule in `cluster.yaml` and install it again, as in Move. Its Compose router wins either way, so this only tidies up.

### Finish

Once the move has settled, remove the service's Compose config from the private repo and its directory from the Compose host. Until then, the Compose host's Traefik keeps renewing the host's certificate, which keeps a rollback working.

## Known Limitations

- Safari can show `Misdirected Request` for a host still on the Compose host, after visiting a moved host on the same domain. Both are covered by the wildcard certificate, so it reuses the HTTP/2 connection to the cluster, which doesn't serve that host. Accepted until every host on the domain has moved (#449).
- Until LAN DNS points at the cluster, the cluster logs LAN clients with the router's IP, not their own.

## Verify

From the LAN, compare the certificate on each path with the cluster's:

```sh
kubectl -n traefik get secret <codename>-tls -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -serial
echo | openssl s_client -connect <WAN IP>:443 -servername <host> 2>/dev/null | openssl x509 -noout -serial
curl -sS -o /dev/null -w '%{remote_ip} %{http_code}\n' https://<host>/
```

- After moving: the second command prints the same serial as the first, as outside traffic now reaches the cluster through the Compose host. The third prints `<TRAEFIK_IP> 200`.
- After rolling back: the second command prints a different serial, the Compose host's, and once DNS caches expire the third no longer prints `<TRAEFIK_IP>`.
- From outside, load the host on a phone using mobile data. In Grafana's Explore, the VictoriaLogs query `RequestHost:"<host>"` shows the phone's requests, with `ClientHost` matching what an IP-echo site shows on the phone.
