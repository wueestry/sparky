# Architecture

sparky is the configuration of one machine, `spark-1822` (an NVIDIA DGX Spark), that serves an LLM over Tailscale and NetBird only. The host runs straight from a checkout of this repository (`<repo>` in these docs; `/opt` on `spark-1822`): every stack lives in place at `<repo>/<name>/` and is run with Docker Compose or, for host services, systemd. Nothing depends on the checkout being at a particular path.

## Components

| Stack | Runs as | Job |
|---|---|---|
| `litellm/` (+ Postgres) | containers | One OpenAI-compatible endpoint, API keys and spend tracking, in front of every model |
| `traefik/` | container + host systemd timer | HTTPS for NetBird clients: Let's Encrypt certificate (DNS-01, Cloudflare), one route to LiteLLM |
| `models/qwen3.8-flash-next/` | container, GPU | The model engine (TensorFold, MiaAI-Lab's recipe, vendored as a submodule) |
| `models/glm-5.3-flash/` | container, GPU | GLM-5.3-Flash with a DFlash2 drafter (TensorFold, patched by upstream). Run it alone |
| `models/mistral5-nemochonk-nano/` | container, GPU | Mistral 5 Nano (NVFP4 on Mistral's vLLM fork, patched and built into an image by upstream's recipe). Run it alone |
| `models/qwen4-35b-a3b/` | container, GPU | Qwen4-35B-A3B FP8 with a DFlash2 drafter (TensorFold). Shares the GPU memory with `qwen3.8-flash-next`: run one at a time |
| `open-webui/` | container, **parked** | Chat UI, a client of LiteLLM. Stopped for now; no ingress |
| `tailscale/` | host systemd services | `tailscaled` in kernel mode plus a unit that applies the Serve config |
| `netbird/` | host systemd service | the `netbird` daemon in kernel mode (`wt0`); access policies live in the NetBird dashboard |
| `firewall/` | host systemd unit + nftables | Default-deny in both directions (see [`firewall.md`](firewall.md)) |

Docker is **rootless**. That has two consequences the rest of the design leans on: containers have no host bridge, and anything a container sends to the outside is made by the Docker user's processes on the host.

## Request paths

There are two ways in, both WireGuard tunnels:

```
tailnet client  ──(MagicDNS, WireGuard)──> tailscaled :443 ──> 127.0.0.1:4000 ─┐
                                                                               ├─> litellm:4000 ──> qwen3.8-flash-next:8888
netbird client  ──(WireGuard, wt0)──────> traefik :443 ────────────────────────┘
```

- **Tailnet.** `tailscaled` terminates TLS with a real, publicly trusted MagicDNS certificate and forwards `:443` to LiteLLM on loopback (`http://127.0.0.1:4000`). The node is served directly; a Tailscale VIP service declared in `tailscale/services.json` (`svc:litellm`) gives LiteLLM its own tailnet hostname.
- **NetBird.** Peers connect to Traefik on the host's NetBird address, by a public DNS name (`LITELLM_HOST`) that resolves to it. Traefik holds a Let's Encrypt certificate obtained with a DNS-01 challenge, so nothing is reachable from the internet. It has one file-based route and no Docker socket. What a peer may reach is a NetBird policy, enforced on the host in NetBird's own nftables table.
- **The LAN is not a way in.** The firewall drops everything arriving from it, ssh included.
- **Model traffic never leaves the box.** LiteLLM calls `http://qwen3.8-flash-next:8888/v1` container-to-container on the shared network.
- The engines are **not published beyond loopback**: they have no auth by default, and LiteLLM is the one place that holds API keys. They are reachable on `127.0.0.1:8889` / `:8891` for debugging only.

## Networks

| Network | Owner | Members | Purpose |
|---|---|---|---|
| `sparky` | created by hand once (`docker network create sparky`; the top-level `make up` does it), `external: true` everywhere | traefik, litellm, qwen3.8-flash-next, qwen4-35b-a3b | Shared network: Traefik reaches LiteLLM and LiteLLM reaches the engines by container name |
| `litellm-internal` | `litellm/` | litellm, litellm-db | `internal: true`: Postgres is reachable by LiteLLM only, with no route out |
| host ports | — | `traefik` `0.0.0.0:80` and `:443`, `litellm` `127.0.0.1:4000`, `qwen3.8-flash-next` `127.0.0.1:8889`, `qwen4-35b-a3b` `127.0.0.1:8891` | Traefik is on all interfaces so `wt0` can reach it; the firewall is what keeps the LAN out |

Only Traefik publishes on a non-loopback address. Everything else is reached through it or over the shared network.

## The model engine

`models/qwen3.8-flash-next/` runs a recipe it does not own. `upstream/` is a git submodule, pinned and never edited. Upstream's `start.sh` is a rootful `docker run` wrapper, so `scripts/resolve.sh` runs upstream's own `DRY_RUN=1 ./start.sh`, parses the `docker run` it would have executed, and writes `.generated/compose.env` (image, command, mounts) and `.generated/engine.env` (engine variables). `docker-compose.yml` then supplies only what is local: the `sparky` network, the GPU reservation, `ipc: host`, ulimits, the healthcheck and `restart: "no"`. Bumping the submodule is enough to pick up a new serve flag or checkpoint pin; `make update` verifies the resolver still understands upstream.

The engine claims about 90 GiB of the GB10's unified memory eagerly, which is why it never restarts by itself and why the top-level `Makefile` acts on one service at a time and never stops the others.

## State and secrets

| What | Where | In git |
|---|---|---|
| Per-stack settings and secrets | `<stack>/.env` (`root:docker 640`) | no, only `.env.example` |
| LiteLLM database (keys, spend) | external Docker volume `litellm-db` | no |
| Let's Encrypt account, key and certificate | Docker volume `traefik-acme` | no |
| Open WebUI users and chats (parked) | external Docker volume `open-webui` | no |
| Resolved engine config | `models/qwen3.8-flash-next/.generated/` | no |
| Model weights, kernel cache | default `/opt/hf/.cache/...`; set `HF_CACHE`, `KERNEL_CACHE`, `STATE_DIR`, `LOG_DIR` in `models/qwen3.8-flash-next/.env` | no |
| Firewall ruleset and state | `/etc/sparky-firewall/`, `/var/lib/sparky-firewall/`, `/run/sparky-firewall/` | no |

The databases are **external** volumes, created once by hand, so `docker compose down -v` can never delete keys, spend history or chats. Models are declared in `litellm/config.yaml` and `STORE_MODEL_IN_DB` is off, so the model list is version-controlled.

## Offline by default

The host firewall closes the internet, so the steady state must not need it. Loading models is offline (`HF_HUB_OFFLINE=1`); LiteLLM and Open WebUI have their telemetry and version checks off (these would only fail, noisily, against the firewall). What does need the internet is operations: `git pull`, `docker compose pull`, `make prepare`, OS updates. Those run inside a deliberate `make disable` … `make enable` window. The one automatic exception is certificate renewal: `sparky-cert-renew.timer` checks daily and, only when the certificate has under 29 days left, opens an egress-only window of at most 10 minutes (see [`traefik/`](../traefik/README.md)).

## How a change reaches the host

```
edit → commit → push → ssh host: git -C <repo> pull --ff-only --recurse-submodules → apply in the stack
```

Applying depends on the stack: model stacks run `make up` (after `make update` for a new upstream commit), other stacks run `docker compose up -d`. Host services (`tailscale/`, `netbird/`, `firewall/`) have a `make install` that copies their helper and unit into place; the repo checkout is not what systemd runs, so a transient timer never depends on the checkout being present or current.

## Conventions

- **Tags float in `.env.example`, pin in the host `.env`.** A fresh `cp .env.example .env` should boot; production should pin an immutable tag or a digest.
- **`no-new-privileges`, bounded json-file logs and healthchecks** on every container.
- **Compose files fail early on a missing secret** (`${VAR:?message}`), so a half-configured stack does not start.
- **Each host service ships its own tests** (`firewall/test-ruleset.sh`, `tailscale/test-serve.sh`, `traefik/test-renew.sh`, `models/qwen3.8-flash-next/test-resolve.sh`) that stub what they must and touch no real system.
