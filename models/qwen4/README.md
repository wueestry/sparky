# qwen4

Qwen4-35B-A3B (FP8) with the DFlash2 speculative drafter, on [TensorFold](https://github.com/ashhart/TensorFold). Recipe by [MiaAI-Lab](https://github.com/MiaAI-Lab); this folder is the compose overlay that runs it the way this repo runs engines (see [`../README.md`](../README.md)).

```
litellm ──> qwen4:8891/v1      (traefik network, no router of its own)
host    ──> 127.0.0.1:8891     (loopback, for curl)
```

Served as `qwen4-35b-a3b` through LiteLLM (entry in [`../../litellm/config.yaml`](../../litellm/config.yaml)); the engine itself answers to `Qwen4-35B-FP8`.

## What it needs on the host

- Docker image `tensorfold:source`. It is not built here: it comes from the dgx-hub recipe (`models/qwen4-35B-fp8-dgx-spark/scripts/rebuild.sh`) and already exists on this host. Rebuild it there if it is ever pruned.
- Checkpoint `Qwen/Qwen4-35B-A3B-FP8` and drafter `RadixArk/Qwen4-35B-A3B-Dflash2` in the Hugging Face cache (default `~/.cache/huggingface`, mounted read-only). `make check` verifies both.
- The `traefik` network (`traefik/` up first).

## Run

```bash
make up        # pre-flight, start, wait for /health (loading takes minutes)
make smoke     # one completion on 127.0.0.1:8891
make logs
make down      # frees the GPU memory
```

From the repo root: `make up engine=qwen4`.

Settings are in `.env` (optional, see `.env.example`). Defaults reproduce the dgx-hub container: 1M context, 16 streams, FP8 KV cache, 16 GiB prompt cache, vision, thinking on, DFlash2 drafter.

## Differences from the dgx-hub `start.sh`

- No `--restart unless-stopped`: `restart: "no"`, so the engine never starts by itself beside another one (GPU memory is shared with `qwen38`; `make up` refuses while `qwen38` runs).
- Joins `traefik` instead of `dgx-hub-net`; the container is named `qwen4`, not `qwen4-35b-a3b-fp8`.
- Snapshot paths are resolved inside the container, not pinned by hash.
- Not carried over: start.sh's copy of a fallback `tokenizer.json` / `chat_template.jinja` into a checkpoint that lacks them (the current checkpoint has both), and the `DROP_CACHES` `sudo` step.
