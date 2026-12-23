# sparky

<p align="center">
  <img src="sparky.svg" alt="sparky" width="220" height="260">
</p>

Configuration for the NVIDIA DGX Spark workstation `spark-1822` — a single-box, self-hosted LLM setup:

- **`models/`** — one stack per self-contained model recipe, GPU-accelerated on the GB10, starting with **Qwen3.8 Flash Next** on [MiaAI-Lab's TensorFold recipe](https://github.com/MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold) (vendored as an unpatched git submodule, rootless-compatible).
- **LiteLLM** as the OpenAI-compatible gateway in front of the models (keys, routing, spend tracking).
- **Tailscale** and **NetBird** as host services (kernel mode): the only two ways in (peer-to-peer over WireGuard; no public DNS, no public ports, nothing from the LAN).
- **Host firewall** (nftables, default-deny both ways): only Tailscale and NetBird may reach the host. The internet, container registries included, is closed unless you turn the firewall off on purpose.
- **Open WebUI** (the chat UI) is parked: stopped for now, kept in `open-webui/`.

## Topology

Two ingress paths, both over WireGuard, into the same backend:

```
tailnet client  ──(MagicDNS, WireGuard)──>  tailscaled :443  ──>  litellm 127.0.0.1:4000  ──>  model
netbird client  ──(WireGuard, wt0)──────>  traefik :443     ──>  litellm:4000            ──>  model
```

`traefik`, `litellm` and the stacks under `models/` sit on a shared Docker network named `sparky` (created once, `docker network create sparky`; `make up` does it); LiteLLM reaches the engines by container name. Tailscale and NetBird run on the host, outside Docker. The LAN is closed to the host: no ssh, no web, no mDNS.

TLS: both paths present publicly trusted certificates, so clients need nothing installed. Tailscale uses its MagicDNS certificate; on the NetBird side Traefik gets one from Let's Encrypt with a DNS-01 challenge through Cloudflare (see [`traefik/README.md`](traefik/README.md)).

## Layout

```
.
├── tailscale/     # Tailscale host service — declarative Serve config + apply helper
├── netbird/       # NetBird host service — settings + join commands
├── firewall/      # Host firewall (nftables): Tailscale + NetBird only, internet closed by default
├── models/        # one subfolder per model recipe (qwen3.8-flash-next/ …), served behind litellm
├── litellm/       # LiteLLM gateway (+ Postgres) in front of models/
├── traefik/       # HTTPS for NetBird clients (Let's Encrypt via Cloudflare DNS)
├── open-webui/    # Open WebUI (parked: stopped, not wired to anything)
├── docs/          # Architecture and implementation docs
├── Makefile       # top-level service control (up / down)
├── sparky.svg     # Project logo (AI self-portrait)
├── CHANGELOG.md
├── LICENSE
└── README.md
```

Each stack has its own `README.md` — start there for deploy / configure / upgrade details.

## Components

| Stack | Role | URL on LAN |
|---|---|---|
| [`tailscale/`](tailscale/) | Tailscale as a host service (`tailscaled`, kernel mode) — Serve config fronts LiteLLM, applied by a small helper | `https://spark-1822.<tailnet>.ts.net` |
| [`netbird/`](netbird/) | NetBird as a host service (`netbird` daemon, kernel WireGuard, `wt0`); policies live in the NetBird dashboard | `https://<LITELLM_HOST>` |
| [`traefik/`](traefik/) | Traefik v3: Let's Encrypt certificate (DNS-01, Cloudflare) and one route to LiteLLM for NetBird clients; a timer renews through the firewall | `https://<LITELLM_HOST>` |
| [`firewall/`](firewall/) | Default-deny nftables firewall: in only from Tailscale and NetBird (out also to the LAN), no registry/hostname allow-list. `make disable` / `make enable` to reach the internet on purpose; audit mode, confirm-or-revert applies | host-level |
| [`models/qwen3.8-flash-next/`](models/qwen3.8-flash-next/) | Qwen3.8 Flash Next on TensorFold (MiaAI-Lab recipe as an unpatched submodule, rootless-compatible, ~5 concurrent streams, 262k context). Reached only through LiteLLM | `127.0.0.1:8889` on the host |
| [`models/glm-5.3-flash/`](models/glm-5.3-flash/) | GLM-5.3-Flash + DFlash2 drafter on TensorFold (MiaAI-Lab recipe as an unpatched submodule, 4 streams). Needs ~100 GiB: run it alone. Reached only through LiteLLM | `127.0.0.1:8892` on the host |
| [`models/mistral5-nemochonk-nano/`](models/mistral5-nemochonk-nano/) | Mistral 5 Nano (NemoChonk 95B-A7B) on MiaAI-Lab's nemochonk-engine (unpatched submodule, 512K context, 8 streams; `ABLIT=1`: partly abliterated weights). Run it alone. Reached only through LiteLLM | `127.0.0.1:8893` on the host |
| [`models/qwen4-35b-a3b/`](models/qwen4-35b-a3b/) | Qwen4-35B-A3B FP8 + DFlash2 drafter on TensorFold (MiaAI-Lab recipe as an unpatched submodule, 1M context, 16 streams). Shares the GPU with `qwen3.8-flash-next`: run one at a time. Reached only through LiteLLM | `127.0.0.1:8891` on the host |
| [`litellm/`](litellm/) | LiteLLM OpenAI-compatible gateway + Postgres: one endpoint and key set for every model under `models/` | Tailscale or NetBird URL above |
| [`open-webui/`](open-webui/) | Open WebUI chat UI over LiteLLM. **Parked** — stopped, no ingress | — |

## Host

| | |
|---|---|
| Hardware | [NVIDIA DGX Spark](https://amzn.to/47ZeWqZ) |
| Hostname | `spark-1822.local` |
| OS | Ubuntu (kernel `6.17.0-nvidia`), aarch64 |
| GPU | NVIDIA GB10 (compute capability 12.1, 124 GiB VRAM) |
| Docker | 29.x + Compose v2 |
| GPU runtime | `nvidia-container-toolkit` 1.19 (CDI mode) |

## First-time setup

On a fresh host, in order:

1. **Create the shared Docker network** (`make up` also does this on first use):

   ```bash
   docker network create sparky
   ```

2. **Bring up the services.** The Qwen recipe is a git submodule and downloads ~96 GiB the first time; the gateway needs secrets in its `.env` (see [`litellm/README.md`](litellm/README.md)):

   ```bash
   cd <repo> && sudo git submodule update --init models/qwen3.8-flash-next/upstream
   cd <repo>/models/qwen3.8-flash-next && make prepare && make up      # see models/qwen3.8-flash-next/README.md
   cd <repo>/litellm       && cp .env.example .env         # fill the three secrets
   docker volume create litellm-db && make up
   ```

3. **Tailscale** — install it from [Tailscale's package](https://tailscale.com/kb/1031/install-linux), then:

   ```bash
   cd <repo>/tailscale
   make check && make install       # helper + boot-time unit; services.json goes to /etc/sparky-tailscale
   make up                          # log the host in (open the printed URL)
   make apply                       # serve the node and svc:litellm → LiteLLM
   ```

   The node registers as `spark-1822.<tailnet>.ts.net` with a publicly trusted MagicDNS cert. For `https://litellm.<tailnet>.ts.net`, create the `svc:litellm` [VIP Service](https://tailscale.com/kb/1417/services) in the admin console — see [`tailscale/README.md`](tailscale/README.md).

4. **NetBird** — install it from [NetBird's package](https://docs.netbird.io/how-to/installation#ubuntu), then:

   ```bash
   cd <repo>/netbird
   make install && cp .env.example .env
   make up                          # log the host in (open the printed URL)
   ```

   Then allow your clients to reach this peer on `tcp/443` and `tcp/22` under Access Control in the NetBird dashboard — see [`netbird/README.md`](netbird/README.md).

   For HTTPS, point a DNS name at the NetBird IP and start Traefik while the internet is still open: [`traefik/README.md`](traefik/README.md).

5. **Check you can ssh in over both** (`ssh spark-1822` over the tailnet, and over the NetBird IP) before the next step: the LAN stops working for everything but outbound.

6. **Lock the host down with the firewall** — after Tailscale and NetBird (it depends on them) and from an SSH session over one of them, with a second one open:

   ```bash
   cd <repo>/firewall
   cp .env.example .env             # check LAN_CIDR (outbound only)
   make check && make install && make apply   # `make apply MODE=audit` first: logs, blocks nothing; reverts in 2 min…
   make confirm                     # …unless you run this from a SECOND ssh session
   make audit-report                # a few days later; then plain `make apply` (enforce is the default) and confirm again
   ```

   From then on the internet is closed by default: pulling images, downloading models, `git pull` and OS updates need `make disable` … `make enable` (see below and [`firewall/README.md`](firewall/README.md)).

## Deploy workflow

The host runs straight from a checkout of this repo — every stack lives in place at `<repo>/<name>/`. Nothing requires a particular location (compose files use relative paths and `make install` copies host helpers to `/usr/local/bin` and `/etc`); on `spark-1822` the checkout is `/opt`, and the commands in these docs write `<repo>` for wherever yours is. Edit locally, commit, push; then pull on the host:

```bash
ssh spark-1822 'sudo git -C <repo> pull --ff-only --recurse-submodules'
```

With the firewall installed, the host can't reach GitHub until you turn the firewall off for the pull (it re-enables itself, and always on reboot):

```bash
ssh spark-1822 'make -C <repo>/firewall disable MINUTES=10 \
  && sudo git -C <repo> pull --ff-only --recurse-submodules; make -C <repo>/firewall enable'
```

Anything else that downloads (`docker compose pull`, `make prepare`, `apt upgrade`) follows the same pattern: `make -C <repo>/firewall disable`, do it, `make -C <repo>/firewall enable`.

After the pull, apply the change in the relevant stack (each stack's README has details):

- **Model stacks** (`models/<name>/`) — `cd <repo>/models/<name> && make up`; to pick up a new upstream recipe commit, `make update` there first (see the stack's README).
- **Other stacks** — `cd <repo>/<name> && docker compose up -d`.

Host-local files outside git stay put across pulls — each stack's `.env` (secrets), generated `.generated/` directories, and `*.bak` backups are all gitignored.

## Managing the services

The top-level [`Makefile`](Makefile) (run it from `<repo>`) is a thin wrapper over the LLM services — it acts on **one service at a time and never touches the others**:

```bash
make up engine=qwen3.8-flash-next                # Qwen3.8 Flash Next (models/qwen3.8-flash-next; `make prepare` there first)
make up engine=qwen4-35b-a3b                 # Qwen4-35B-A3B FP8 (models/qwen4-35b-a3b; `make prepare` there first, stop qwen3.8-flash-next first)
make up engine=litellm               # the gateway (no GPU)
make up engine=glm-5.3-flash                 # GLM-5.3-Flash (models/glm-5.3-flash; `make prepare` there first, stop the others first)
make up engine=mistral5-nemochonk-nano       # Mistral 5 Nano (models/mistral5-nemochonk-nano; `make prepare` there first, stop the others first)
make down engine=qwen3.8-flash-next              # stop just that one; the rest keep running
```

Services are `qwen3.8-flash-next`, `qwen4-35b-a3b`, `glm-5.3-flash`, `mistral5-nemochonk-nano`, `litellm`, `traefik`. `up engine=qwen3.8-flash-next` delegates to that stack's own `make up` (pre-flight checks, then waits for `/health`); `litellm` runs `make up` in `litellm/`, `traefik` runs `docker compose up -d`. `up` and `down` of an engine also restart LiteLLM so it lists only the running models. For what's running use `docker ps -a`; for what's actually on the GPU use `nvidia-smi`.

The Qwen engine claims ~90 GiB of the GB10's unified memory eagerly and can't co-reside with another eager engine. The Makefile deliberately **doesn't** enforce that trade-off — run `make down engine=<other>` first when you add a second engine under `models/` and need the whole GPU (a "running" container isn't necessarily on the GPU).

## Conventions

- **Image tags float by default, pin in production.** The committed `.env.example` files use floating tags (`latest`, or `main-stable` for LiteLLM) so a fresh `cp .env.example .env` bootstraps to a working state without anyone having to look up the current release. **For production deployments, override in your host-local `.env` with a specific, reproducible pin** — an immutable tag (`v2.11.X`, `v0.20.2`) when the registry publishes one, or a content-digest pin (`<tag>@sha256:…`) when only floating tags exist. Each per-service `.env.example` shows the pin format inline.
- **Model stacks** under `models/<name>/`: `.env` holds host-wide values (cache paths, token, the recipe's own knobs); a vendored upstream recipe lives in an unpatched `upstream/` submodule, and a generated `.generated/` directory (gitignored) carries what the compose file needs from it. See [`models/README.md`](models/README.md).
- **Ports.** The model stacks bind their API to `127.0.0.1` only; so does `litellm` (`:4000`); `traefik` publishes `:80` and `:443` on every interface so NetBird peers can reach it, and the firewall keeps everyone but Tailscale and NetBird out.
- **Permissions.** On `spark-1822`, `/opt/<stack>/` is `root:root`; if you run from a home-directory checkout instead, the Docker user just needs to read it. The `.env` files are `root:docker 640` so the `docker`-group user reads them and runs compose without sudo. Editing configs requires `sudo`.
- **Supply chain.** Every third-party Docker image is referenced by tag in `.env.example` (floating for first-bootstrap convenience; pin in your host-local `.env` for production).

## Repo housekeeping

- [`CHANGELOG.md`](CHANGELOG.md) — [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format, [SemVer](https://semver.org/spec/v2.0.0.html) versioning.
- [`docs/`](docs/) — how it is built: [`architecture.md`](docs/architecture.md) (request paths, networks, state) and [`firewall.md`](docs/firewall.md) (the firewall, rule by rule).
- [`LICENSE`](LICENSE) — MIT.
- [`sparky.svg`](sparky.svg) — project mascot. Drawn by the AI that helped build this repo, as a self-portrait.

## Contributions
- This work is heavily based on [sparky](https://github.com/a1exus/sparky) by a1exus
