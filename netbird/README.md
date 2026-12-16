# netbird

[NetBird](https://netbird.io) as a **host service**, the second of the two ways in (the other is [Tailscale](../tailscale/)). The `netbird` daemon (from NetBird's package, kernel WireGuard, running as root) joins this machine to your NetBird network as interface `wt0`. This directory holds the settings and the commands to join; there is nothing to "apply" at boot, because the daemon remembers its login.

```
netbird peer ──(WireGuard, wt0)──> https://<LITELLM_HOST>  ──>  traefik  ──>  litellm ──> qwen*
```

[`traefik/`](../traefik/) terminates TLS on `:443` with a Let's Encrypt certificate, so clients need nothing installed. `LITELLM_HOST` is a public DNS name whose A record is this peer's NetBird IP. Use the name, not the IP: Traefik routes by hostname.

## Files

```
netbird/
├── Makefile        # check / install / up / down / status / logs
├── .env.example    # NB_HOSTNAME, NB_MANAGEMENT_URL, NB_UP_ARGS
└── README.md
```

## Install

1. **Install NetBird** from its package repository: <https://docs.netbird.io/how-to/installation#ubuntu>.
2. **Install the service, configure, log in:**

   ```bash
   cd <repo>/netbird
   make check            # (fails until the service is installed: that is fine)
   make install          # `netbird service install` + start + enable at boot
   cp .env.example .env  # hostname; NB_MANAGEMENT_URL only for a self-hosted server
   make up               # `netbird up --hostname=… --disable-dns` — open the printed URL to log in
   make status
   ```

   `--disable-dns` keeps NetBird from rewriting the host's resolver (the one Docker's containers inherit); drop it from the `Makefile` if you want NetBird DNS on this machine.
3. **Allow your clients in the dashboard.** In **Access Control → Policies**, allow your user group(s) to reach this peer on `tcp/443` (and `tcp/22` for ssh). NetBird denies everything a policy does not allow.

## Access control

Unlike Tailscale, NetBird enforces its policies **on the peer**, with its own nftables chains (table `netbird`). The sparky firewall ([`firewall/`](../firewall/)) accepts everything arriving on `wt0` and leaves the decision to those chains, so a NetBird policy is the access control, exactly as tailnet ACLs are for Tailscale. Don't start the daemon with `--disable-firewall` (that turns the enforcement off, leaving `wt0` wide open to every peer in your network).

Traefik is published on `0.0.0.0:443` (see [`traefik/`](../traefik/)): that is what lets `wt0` reach it, and the host firewall is what keeps the LAN out.

## Firewall

The host firewall lets `netbird`'s own connections out (management, signal, relay and peers) by their socket mark, `0x1bd00`, so no IP list is needed, and accepts `wt0` in and out. **Verify the mark on your version** the first time: run the firewall in `MODE=audit` (`make apply MODE=audit` in `firewall/`), `make up` here, then `make audit-report` there. Any NetBird traffic listed as "would be blocked" means the mark differs; fix it in `firewall/ruleset.nft.in`.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| `make status`: `Disconnected` / management `Disconnected` | The firewall is blocking the daemon (mark mismatch, above), or the clock is off. Try `make disable` in `firewall/`; if it connects, it is the mark. |
| Peer connected, `https://<LITELLM_HOST>` hangs | No policy allows your client to `tcp/443`, or Traefik isn't up (`docker ps`). |
| `<netbird-ip>` hangs from everywhere, even from the host itself | Tailscale's own netfilter rules drop `100.64.0.0/10` sources that don't arrive on `tailscale0`, which includes NetBird's addresses. `make apply` in `firewall/` turns them off (`tailscale set --netfilter-mode=off`); a `revert` to no firewall turns them back on. |
| Peer connected only through a relay | Normal when direct UDP is blocked; slower, still works. |
| The name does not resolve on a client | Its DNS server filters answers in `100.64.0.0/10` (rebinding protection): allow the domain there, or serve the record through NetBird DNS. |
