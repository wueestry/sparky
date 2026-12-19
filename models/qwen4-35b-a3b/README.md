# qwen4-35b-a3b

[Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B-FP8) (FP8) with the [DFlash2](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2) speculative drafter, served by [TensorFold](https://github.com/ashhart/TensorFold)'s engine on the DGX Spark's single GPU, using [MiaAI-Lab's recipe](https://github.com/MiaAI-Lab/Qwen4-35B-FP8-DGX-Spark). OpenAI-compatible API, 1M-token window, 16 concurrent streams, vision input. Upstream's README has the benchmarks and the engine details; this page covers how it is wired into this repo.

It is reached through [`litellm/`](../../litellm/) as model `qwen4-35b-a3b`. The engine itself has **no public route** (it has no auth). For debugging it listens on `127.0.0.1:8891` on the host.

| | |
|---|---|
| Container | `qwen4-35b-a3b` (on the `sparky` network, port 8891) |
| Memory | Claims a large share of the GB10's unified memory (16 streams × 1M context, 16 GiB prompt cache). **Never run it beside `qwen3.8-flash-next`**: `make up` refuses |
| Disk | Checkpoint and drafter in the Hugging Face cache; the `tensorfold:source` image |
| Restart policy | `no`: start it deliberately |

## How it relates to upstream

Same split as [`../qwen3.8-flash-next`](../qwen3.8-flash-next/): `upstream/` is a git submodule, pinned to a commit and **never edited here**, and this folder only decides *how* the container runs.

| Decided by upstream (via the submodule) | Decided here (`docker-compose.yml`) |
|---|---|
| image (`tensorfold:source`) and its Dockerfile | network: `sparky`, no host networking, no host port beyond loopback |
| every `tensorfold-native serve` argument, checkpoint and drafter snapshot | GPU reservation, `ipc: host` |
| all `TENSORFOLD_*` / `TF_FLASHNEXT_*` / `TF_QMMF_*` tuning | healthcheck, logging, restart policy, `no-new-privileges` |

`scripts/resolve.sh` joins the two: it runs upstream's own `DRY_RUN=1 ./start.sh`, which prints the `docker run` it *would* execute, and turns that into `.generated/compose.env` (image, command, mounts) and `.generated/engine.env` (engine variables). A new serve flag or tuning default reaches this stack by bumping the submodule. `make update` verifies that still holds; `./test-resolve.sh` covers the resolver (stub `docker`, fake Hugging Face cache, no GPU).

What this host sets differently from upstream's defaults is in `.env.example`: `PORT=8891` (upstream's 8888 is `qwen3.8-flash-next`'s) and `CONTEXT=1048576` (upstream defaults to 524288).

Differences from upstream's `start.sh`, besides the container runtime:

- `restart: "no"` instead of `unless-stopped`: the engine never starts by itself beside another one.
- Not carried over: `drop_caches` via `sudo`, and the copy of a fallback `tokenizer.json` / `chat_template.jinja` into a checkpoint that lacks them (the current checkpoint has both).
- A checkpoint outside `HF_CACHE` (`MODEL_DIR`) is refused: only the cache is mounted.

## Network access (host firewall)

With the host firewall ([`firewall/`](../../firewall/)) the internet is closed by default: `make prepare` (building the image), `make update`'s `git fetch`, `git submodule update`, and any `hf download` need it turned off for the duration. Serving does not.

```bash
make -C <repo>/firewall disable MINUTES=60
make prepare
make -C <repo>/firewall enable
```

## First-time setup

Prerequisites: rootless Docker with the NVIDIA runtime, the `sparky` Docker network (`docker network create sparky`), and the checkpoint `Qwen/Qwen4-35B-A3B-FP8` plus the drafter `RadixArk/Qwen4-35B-A3B-Dflash2` in the Hugging Face cache (`hf download <repo>`; the cache defaults to `~/.cache/huggingface`, override with `HF_CACHE` in `.env`).

```bash
git submodule update --init models/qwen4-35b-a3b/upstream   # once, after cloning
cd models/qwen4-35b-a3b
cp .env.example .env        # `make` also does this on first run
make prepare                # builds tensorfold:source from upstream/TensorFold if it is missing
make up                     # pre-flight checks, then waits until /health answers (minutes)
make smoke                  # one chat completion over the loopback port
```

The image is built only when it is missing (`REBUILD=1 make prepare` forces it). On a host that already has `tensorfold:source` from another checkout of this recipe, `make prepare` reuses it.

Every knob of the recipe works in `.env` under upstream's own name (`CONTEXT`, `PARALLEL`, `VISION`, `KV_DTYPE`, `THINKING`, `DFLASH`, `MODEL_ID`, …; see `upstream/scripts/config.sh`). `make env` re-resolves after a change; `make up` does it for you.

## Day to day

```bash
make status                 # container + /health
make logs
make down                   # frees the GPU memory
make up                     # …and back
```

From the repo root: `make up engine=qwen4-35b-a3b`.

## Updating from upstream

```bash
cd models/qwen4-35b-a3b
make update                 # fetch, show commits and what changed in start.sh/config.sh/rebuild.sh, bump the submodule, re-resolve
make prepare check up smoke
git add upstream && git commit -m "chore(qwen4-35b-a3b): bump upstream to <sha>"
```

If upstream changes the *shape* of its dry-run output, `make update` fails and puts the submodule back; read the diff it prints and adapt `scripts/resolve.sh`. Treat the weekly dependabot submodule PR as a prompt to run these steps, not as something safe to merge unchecked.
