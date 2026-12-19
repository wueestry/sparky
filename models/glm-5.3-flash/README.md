# glm-5.3-flash

[GLM-5.3-Flash](https://huggingface.co/Mia-AiLab/GLM-5.3-Flash-EXL3-2.5bpw) (EXL3 2.5bpw) with the [DFlash2](https://huggingface.co/incoai/GLM-5.3-Flash-DFlash2) drafter, served by [TensorFold](https://github.com/ashhart/TensorFold) with the engine patches of [MiaAI-Lab's recipe](https://github.com/MiaAI-Lab/GLM-5.3-Flash-1210-DGX-Spark), on one DGX Spark. OpenAI-compatible API, up to 786,432 tokens per request from a shared KV pool, 4 streams, image and video input. Thinking is off unless a request asks for it.

It is reached through [`litellm/`](../../litellm/) as model `glm-5.3-flash`. The engine has no public route and no auth; for debugging it listens on `127.0.0.1:8892`.

**Licence:** the DFlash2 drafter is CC BY-NC-ND 4.0 (non-commercial). Set `DRAFTER=mtp` or `DRAFTER=none` in `.env` to serve without it.

| | |
|---|---|
| Container | `glm-5.3-flash` (on the `sparky` network, port 8892) |
| Memory | Needs about 100 GiB of unified memory. **Run it alone**: `make up` refuses beside another engine |
| Disk | Weights in `~/.cache/glm53-single-spark` (about 105 GiB, shared with any other checkout of the recipe); image `tensorfold-glm53-spark:<hash>` |
| Restart policy | `no`: start it deliberately |

## Setup

Building the image and downloading weights need the internet (`make -C ../../firewall disable MINUTES=120` if the firewall is on).

```bash
git submodule update --init models/glm-5.3-flash/upstream   # once, after cloning
cd models/glm-5.3-flash
make prepare                # builds the image (long) and downloads whatever weights are missing
make down -C ../qwen3.8-flash-next   # free the GPU first
make up                     # pre-flight checks, then waits for /health
make smoke
```

`make status`, `make logs` and `make down` work as in the other stacks. From the repo root: `make up engine=glm-5.3-flash`.

## How it relates to upstream

`upstream/` is a pinned submodule and is never edited. `scripts/resolve.sh` runs upstream's `DRY_RUN=1 ./start.sh` and takes the image, serve arguments, engine variables and mounts from the `docker run` it prints. It also uses upstream's functions to write the `config.json` overlay and chat template into `.generated/state/`. `docker-compose.yml` decides how the container runs.

Not carried over from upstream's `start.sh`:

- **Memory guard.** Upstream stops the server when available memory stays under 2.5 GiB. Nothing does that here, so do not start other memory-hungry work beside it: on the GB10 running out of unified memory can hang the host.
- **Context retry.** If the engine refuses the context window for lack of memory, set a smaller `CONTEXT` in `.env`.
- Two-Spark and four-Spark modes.

Every knob in `upstream/scripts/config.sh` works in `.env`. `make update` bumps the submodule and verifies the resolver still fits; `./test-resolve.sh` covers it (stub `docker`, fake weights).
