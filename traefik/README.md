# traefik

HTTPS for [NetBird](../netbird/) clients: Traefik v3 with a Let's Encrypt certificate and one route, `https://<LITELLM_HOST>` → `litellm:4000`. Tailscale clients don't pass through here; `tailscaled` has its own certificate.

Traefik proves control of the domain with a **DNS-01** challenge (a temporary TXT record created through Cloudflare's API), so Let's Encrypt never connects to this host. Routes are files (`dynamic/`), and there is no Docker socket mount.

## Setup

1. **DNS:** in Cloudflare add an `A` record, `LITELLM_HOST` → this host's NetBird IP, **DNS only** (grey cloud). The address is visible publicly, but only NetBird peers can reach it.
2. **Token:** create a Cloudflare API token with `Zone:DNS:Edit` and `Zone:Zone:Read`, limited to that zone.
3. **Start**, while outbound internet is open:

   ```bash
   cp .env.example .env && chmod 600 .env   # LITELLM_HOST, LE_EMAIL, CF_DNS_API_TOKEN
   make up
   make cert       # issuer should be Let's Encrypt, usually within two minutes
   make install    # the renewal timer
   ```

4. In NetBird, allow your clients to reach this peer on `tcp/443`.

Use `ACME_CA_SERVER` (staging) when experimenting: Let's Encrypt rate-limits repeated requests. Delete the `traefik-acme` volume when switching between staging and production.

## Renewal

The firewall blocks the internet, so Traefik cannot renew by itself. `sparky-cert-renew.timer` checks daily. Only when the certificate has fewer than 29 days left does it open an egress-only window (`sparky-firewall open`, 10 minutes at most), restart Traefik, wait for the new certificate and close the window. Inbound stays filtered, but every container has internet access during the window. The restart interrupts requests in progress. If it fails, it tries again the next day.

`make renew` runs the check now, `make logs` shows the results, `make test` tests the script.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| Certificate is `TRAEFIK DEFAULT CERT` | Issuance hasn't finished or failed: `docker logs traefik`. Usually the token's permissions, or the firewall is closed. |
| 404 | The request used the IP or another name; only `LITELLM_HOST` is routed. |
| 502 | LiteLLM isn't up, or isn't on the `sparky` network. |
