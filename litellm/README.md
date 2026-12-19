# litellm

[LiteLLM](https://docs.litellm.ai/) proxy: the single OpenAI-compatible front door for every model under [`models/`](../models/). Clients authenticate to LiteLLM with a key, pick a model by name, and never see the engines behind it.

```
tailnet client ──> tailscaled (TLS) ──> 127.0.0.1:4000 ─┐
netbird client ──> wt0 ──> traefik (TLS) ───────────────┴─> litellm:4000 ──> qwen3.8-flash-next:8888   (models/qwen3.8-flash-next)
                                                               │
                                                               └─ litellm-db (Postgres: keys, spend)   [private network, not on `sparky`]
```

- Over Tailscale: `https://spark-1822.<tailnet>.ts.net` (served by `tailscaled`; see [`tailscale/README.md`](../tailscale/README.md), which also covers the `svc:litellm` name).
- Over NetBird: `https://<LITELLM_HOST>` with a Let's Encrypt certificate (see [`traefik/README.md`](../traefik/README.md)).
- Direct on the host: `http://127.0.0.1:4000`. There is no LAN access: the host firewall accepts only Tailscale and NetBird.
- Admin UI: `/ui`, log in with the master key.

## Setup

```bash
cd <repo>/litellm
cp .env.example .env
# fill LITELLM_MASTER_KEY (sk-…), LITELLM_SALT_KEY, POSTGRES_PASSWORD:  openssl rand -hex 24
docker network create sparky         # once; shared with the model stacks
docker volume create litellm-db      # once; external so `down -v` can never delete keys
make up
```

The password is embedded in a URL, so keep it to hex or alphanumerics.

```bash
curl -s https://spark-1822.<tailnet>.ts.net/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.8-flash-next","messages":[{"role":"user","content":"Say hi."}]}'
```

The master key is for admin use. Issue one virtual key per client (`/key/generate`, or the UI) so you can rotate or revoke them independently.

## Models

`config.yaml` is **generated** and committed (`STORE_MODEL_IN_DB=False`, so the model list is version-controlled and reviewable). Do not edit it; `make config` rebuilds it:

```bash
# once per stack, and after changing its .env or bumping its upstream/:
make -C <repo>/models/qwen3.8-flash-next env
make -C <repo>/models/qwen4-35b-a3b env
cd <repo>/litellm
make -C ../firewall disable MINUTES=10   # only if the price list must be (re)downloaded
make config                              # REFRESH=1 re-downloads the prices
git diff config.yaml && make sync
```

Where each part comes from:

| In `config.yaml` | From |
|---|---|
| served name (`model: hosted_vllm/<name>`), port, container (`api_base`) | the stack's own resolver output (`models/<stack>/.generated/compose.env`, i.e. upstream's recipe) and its `container_name` |
| prices (`model_info`) | [LiteLLM's price list](https://raw.githubusercontent.com/BerriAI/litellm/refs/heads/main/model_prices_and_context_window.json), cached in `.cache/`: the **cheapest** entry from any provider whose model name equals the client-facing name (or `price_as`), case-insensitive; free (0) entries are skipped |
| `router_settings`, `litellm_settings`, `general_settings` | `config.base.yaml` |
| client-facing `name`, `price_as`, extra `litellm_params` (timeouts, `max_tokens`, `api_key`) | `models.json`, keyed by stack |

The client-facing name defaults to the served name, lowercased. Set `"name"` in `models.json` when clients already use another one (`Qwen4-35B-FP8` is exposed as `qwen4-35b-a3b`, which existing keys call). If no price matches, `make config` stops and tells you to add a mapping, e.g. `"qwen3.8-flash-next": {"price_as": "qwen3.8-flash"}` for `qwen3.8-flash-next`; `"price_as": false` leaves a model deliberately unpriced. The prices are hypothetical hosted prices, only there so spend tracking shows plausible numbers for local models.

Backends are reached by container name over the `sparky` network, which is why model stacks need no host ports beyond loopback. `make test` runs the generator's tests.

Defaults chosen for a single GPU: `num_retries: 0` (retrying a failed long request only queues more work), 30-minute timeouts (a 130k-token prefill alone takes about a minute), `drop_params: true` (parameters a backend doesn't know are dropped instead of failing the request).

LiteLLM does not load `config.yaml` itself but `active.yaml` (gitignored): the same file with only the models whose engine container is running. `make sync` rewrites it and restarts `litellm` if it changed (a short gateway outage). Every `make up` and `make down`, from the repo root or in a stack, runs it, so a stopped model is not listed. An engine stopped or started any other way (`docker stop`, a crash, a reboot) is picked up at the next `make sync`.

## Upgrades

`LITELLM_TAG=main-stable` floats; pin a release in your host `.env` for production. `POSTGRES_TAG` is pinned to a major version on purpose: a major upgrade needs a dump and restore. LiteLLM applies its own database migrations on start, so back up first (`docker exec litellm-db pg_dump -U litellm litellm > litellm.sql`).

## Open WebUI

[`open-webui/`](../open-webui/) (parked for now) is the chat UI over this gateway (`OPENAI_API_BASE_URL=http://litellm:4000/v1` plus its own virtual key; see its README for creating the key). Bring this stack up first.
