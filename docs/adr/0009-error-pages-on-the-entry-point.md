---
status: accepted
---

# Error pages on the entry point

When a site is down, visitors should get one clear page on every site, without each app opting in. We attach a Traefik errors `Middleware` to the `websecure` entry point, serving HTTP error pages from the fallback image. This is the one exception to [ADR 0001](0001-gateway-api-over-ingress.md)'s rule that Traefik `Middleware` is attached only through `ExtensionRef` filters.

## Considered Options

- **Per route, like forward-auth:** rejected. An errors `Middleware` can only reach a `Service` in its own namespace, so each app's copy would need `allowCrossNamespace`, which lets any namespace's `Middleware` reach any `Service`.

## Consequences

- Every HTTPS route depends on the `Middleware` existing: if it's deleted or renamed, Traefik builds no `websecure` routers and every site goes down. Unlike forward-auth on the entry point ([ADR 0004](0004-per-route-auth-enforced-by-admission.md)), an outage of the page's pods doesn't; visitors just get a plain error.
- A backend's own body for those errors, such as an API's JSON, is replaced with the HTML page; the status code is kept.
