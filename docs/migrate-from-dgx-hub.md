# Migrating from dgx-hub

Moves the standalone dgx-hub gateway into sparky: LiteLLM, its Postgres (virtual keys, users, teams, spend) and the `qwen4` model server. The Postgres data is **copied** into a new `litellm-db` volume, so the dgx-hub volume is never modified and stays a rollback.

| | dgx-hub (today) | sparky (after) |
|---|---|---|
| Gateway | `dgx-hub-gateway-litellm-1`, host port `8888` on every interface | `litellm`, `https://litellm.<host>` via Traefik, loopback `127.0.0.1:4000` |
| Postgres | `dgx-hub-gateway-postgres-1`, volume `dgx-hub-gateway_dgx-hub-gateway-postgres` (Postgres 16) | `litellm-db`, volume `litellm-db` (Postgres 16 — see below) |
| Redis | `dgx-hub-gateway-redis-1` | not used (`config.yaml` never enabled Redis caching) |
| qwen4 | container `qwen4-35b-a3b-fp8` on `dgx-hub-net` | container `qwen4` on `traefik` ([`models/qwen4/`](../models/qwen4/)) |
| Network | `dgx-hub-net` | `traefik` |

What carries over: all virtual keys (75), users, teams and spend logs (~115k rows) — every client key keeps working. What does not: the Redis data (unused) and the one model row stored in the database (`qwen3.8-flash-next`; sparky reads models from `litellm/config.yaml` and ignores the database's `LiteLLM_ProxyModelTable`).

Expect **downtime from step 4 to step 8** (copying the volume, loading qwen4: a few minutes plus the model load). qwen4 and qwen38 share the GPU; this migration runs qwen4 only.

## Keys that must carry over

| sparky `.env` | value |
|---|---|
| `LITELLM_MASTER_KEY` | dgx-hub's `LITELLM_MASTER_KEY`, unchanged |
| `LITELLM_SALT_KEY` | **the same value as the master key.** dgx-hub never set a salt key, so LiteLLM has been encrypting stored credentials with the master key. A new random salt would make them unreadable |
| `POSTGRES_PASSWORD` | dgx-hub's `POSTGRES_PASSWORD`, unchanged (the copied data directory keeps the password it was created with) |
| `POSTGRES_TAG` | `16-alpine`. The data directory is Postgres 16; a 17 server refuses it. Upgrade later with a dump and restore |

## Steps

Run from the sparky checkout (`<repo>`) unless a step says otherwise. `DGX` is the dgx-hub checkout.

```bash
export DGX=~/Projects/dgx-hub
```

### 1. Preflight

```bash
docker network inspect traefik >/dev/null && echo "traefik network ok"   # else: cd traefik && docker compose up -d
docker image inspect tensorfold:source >/dev/null && echo "qwen4 image ok"
ls ~/.cache/huggingface/hub | grep -E 'Qwen4-35B-A3B'                      # checkpoint + Dflash2 drafter
df -h ~/.local/share/docker | tail -1                                       # room for a second copy of the volume
```

The sparky LiteLLM image (`ghcr.io/berriai/litellm`) is not on this host yet; step 3 pulls it.

### 2. Back up the database (gateway still running)

```bash
docker exec dgx-hub-gateway-postgres-1 pg_dump -U litellm -Fc litellm > ~/litellm-dgx-hub-$(date +%F).dump
ls -lh ~/litellm-dgx-hub-*.dump
docker exec dgx-hub-gateway-postgres-1 psql -U litellm -d litellm -Atc \
  'select count(*) from "LiteLLM_VerificationToken"'   # note the number: 75 when this was written
```

### 3. Write sparky's `.env` from dgx-hub's

No secret is printed.

```bash
cd <repo>/litellm
set -a; . "$DGX/litellm/.env"; set +a        # LITELLM_MASTER_KEY, POSTGRES_PASSWORD
python3 - <<'PY'
import os, re
p = ".env"
s = open(p).read()
vals = {
    "LITELLM_MASTER_KEY": os.environ["LITELLM_MASTER_KEY"],
    "LITELLM_SALT_KEY":   os.environ["LITELLM_MASTER_KEY"],   # see "Keys that must carry over"
    "POSTGRES_PASSWORD":  os.environ["POSTGRES_PASSWORD"],
    "POSTGRES_TAG":       "16-alpine",
}
for k, v in vals.items():
    s = re.sub(rf"^{k}=.*$", lambda m: f"{k}={v}", s, flags=re.M)
open(p, "w").write(s)
PY
unset LITELLM_MASTER_KEY POSTGRES_PASSWORD LITELLM_PORT LITELLM_BIND REDIS_PASSWORD
grep -c '=$' .env     # empty values left: only the commented/optional ones should remain
docker compose config >/dev/null && echo "compose ok"
```

The password goes into a URL (`DATABASE_URL`), so it must be hex or alphanumeric; `_` and `-` are fine, `@ : / ?` are not.

Pull the image now, so the downtime does not include a download. If the [firewall](firewall.md) is enforcing, open it for the pull (`postgres:16-alpine` is already local):

```bash
(cd <repo>/firewall && make disable MINUTES=15)
docker compose pull litellm
(cd <repo>/firewall && make enable)
```

`models/qwen4/.env` is optional: its defaults reproduce the running container.

### 4. Stop dgx-hub (this starts the downtime)

Stop, don't remove: the containers and the volume are the rollback.

```bash
(cd "$DGX/litellm" && docker compose stop)          # litellm, postgres, redis
(cd "$DGX/models/qwen4-35B-fp8-dgx-spark" && docker stop qwen4-35b-a3b-fp8)   # NOT ./stop.sh: that removes the container
docker ps --format '{{.Names}}' | grep -E 'dgx-hub|qwen4' || echo "all stopped"
```

### 5. Copy the Postgres volume

```bash
docker volume create litellm-db
docker run --rm \
  -v dgx-hub-gateway_dgx-hub-gateway-postgres:/from:ro \
  -v litellm-db:/to \
  postgres:16-alpine sh -c 'cp -a /from/. /to/ && echo copied'
# Same content, same size:
for v in dgx-hub-gateway_dgx-hub-gateway-postgres litellm-db; do
  docker run --rm -v $v:/v:ro postgres:16-alpine sh -c 'du -sk /v; ls /v | wc -l'
done
```

The two `du` and file-count lines must match.

### 6. Start the gateway

```bash
cd <repo>/litellm
docker compose up -d
docker compose logs -f litellm          # wait for "Application startup complete"; Ctrl-C
curl -s http://127.0.0.1:4000/health/liveliness
docker exec litellm-db psql -U litellm -d litellm -Atc \
  'select count(*) from "LiteLLM_VerificationToken"'      # must equal the number from step 2
```

If LiteLLM cannot apply its database migrations (a Prisma error in the log), the plain image lacks what the `-database` image has: set `image: ghcr.io/berriai/litellm-database:${LITELLM_TAG}` in `litellm/docker-compose.yml`, `docker compose up -d`, and say so in the changelog. dgx-hub's data was written by `litellm-database:main-stable` (v1.108.0), which is already local.

### 7. Start qwen4

```bash
cd <repo>
make up engine=qwen4          # pre-flight, then waits for /health (minutes)
make -C models/qwen4 smoke
```

### 8. Verify through the gateway (this ends the downtime)

Use an existing **virtual key** from a client, not the master key, to prove the keys survived.

```bash
KEY=sk-...                    # a client's key
curl -s http://127.0.0.1:4000/v1/models -H "Authorization: Bearer $KEY" | python3 -m json.tool | grep '"id"'
curl -s http://127.0.0.1:4000/v1/chat/completions -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"Reply with OK."}],"max_tokens":32}'
```

Then, in the admin UI (`https://litellm.<host>/ui`, master key): Virtual Keys and Usage show the old history. Also check that a request without a key gets `401`.

### 9. Repoint clients

- Direct callers of `http://<host>:8888/v1` → `https://litellm.<host>/v1` (Traefik's CA must be trusted; see [`traefik/README.md`](../traefik/README.md)). Keys are unchanged.
- Open WebUI in sparky already uses `http://litellm:4000/v1`; no change.
- `dgx-hub` published `8888` on every interface; nothing in sparky does. LAN clients must use the HTTPS name.

### 10. Decommission dgx-hub (after a few days of normal use)

```bash
(cd "$DGX/litellm" && docker compose down)          # removes containers, NOT volumes (no -v)
docker rm qwen4-35b-a3b-fp8
# Only when sure you will not go back:
# docker volume rm dgx-hub-gateway_dgx-hub-gateway-postgres dgx-hub-gateway_litellm-redis
```

The other dgx-hub model folders (`bge-m3`, `nemotron3.5-lightning`, `glm-5.3-flash`, `qwen3.8-flash-next`) are not part of this migration: `qwen3.8-flash-next` is `models/qwen38` here, the rest have no sparky stack yet. Their `model_list` entries in dgx-hub's `litellm-config.yaml` are deliberately not copied, since they would point at containers that do not exist on `traefik`.

## Rollback

Until step 10 the dgx-hub volume is untouched, so going back loses only what was written to the sparky copy since step 6.

```bash
make down engine=qwen4; make down engine=litellm; docker stop litellm-db
(cd "$DGX/litellm" && docker compose start)
(cd "$DGX/models/qwen4-35B-fp8-dgx-spark" && docker start qwen4-35b-a3b-fp8)
```

## What to double-check

- Step 6's key count matches step 2's. If not, stop and roll back before any client switches over.
- `restart: "no"` on `qwen4`: unlike dgx-hub's `unless-stopped`, it does not come back after a reboot. Run `make up engine=qwen4` (or add a boot unit) if you want it to.
- `LITELLM_SALT_KEY` is the master key's value by design. Rotating either later means re-entering stored credentials; there are none today (`LiteLLM_CredentialsTable` is empty).
