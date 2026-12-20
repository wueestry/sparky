# mistral5-nemochonk-nano

[Mistral 5 Nano](https://huggingface.co/mistralai/NemoChonk-Nano-95B-A7B-Preview) (NemoChonk 95B-A7B) in [NVFP4](https://huggingface.co/sojufx/NemoChonk-Nano-95B-A7B-Preview-NVFP4) on Mistral's vLLM fork, from [sojufx's recipe](https://github.com/sojufx/Mistral5-NemoChonk-Nano-NVFP4-DGX-Spark), on one DGX Spark. OpenAI-compatible API, up to 1,048,576 tokens of context, 4 streams, vision, tool calls, reasoning.

It is reached through [`litellm/`](../../litellm/) as model `mistral5-nemochonk-nano` (the engine calls it `nemochonk`). The engine has no auth; for debugging it listens on `127.0.0.1:8893`.

**Licence:** the model is under the Mistral 5 Ecosystem Open-Weight License.

| | |
|---|---|
| Container | `mistral5-nemochonk-nano` (on the `sparky` network, port 8000) |
| Precision | Experts and trunk NVFP4; output head, drafter and attention indexer FP8 |
| Memory | About 106 GiB free to start. **Run it alone**: `make up` refuses beside another engine |
| Disk | Weights (66 GB) in `~/models/NemoChonk-Nano-95B-A7B-Preview-NVFP4`; image about 50 GB |
| Start | 5-10 minutes: kernels are compiled at every start of a new container |
| Restart policy | `no`: start it deliberately |

## Setup

Needs the internet (`make -C ../../firewall disable MINUTES=180` if the firewall is on) and the `hf` CLI.

```bash
git submodule update --init models/mistral5-nemochonk-nano/upstream   # once, after cloning
cd models/mistral5-nemochonk-nano
make prepare                # downloads the weights, builds the image (20-30 minutes)
make down -C ../qwen3.8-flash-next   # free the GPU first
make up                     # pre-flight checks, then waits for /health
make smoke
make bench                  # tok/s with 1 and 4 users
```

`make status`, `make logs` and `make down` work as in the other stacks. From the repo root: `make up engine=mistral5-nemochonk-nano`.

### Coming from the previous recipe (tonyd2wild, `VARIANT=E32`)

Stop the engine with `make down` **before** pulling. After pulling, run `git submodule sync` before `git submodule update --init`, because the submodule has a new URL. Then follow the setup above. A `.env` with the old recipe's settings is refused; the new names are in `.env.example`. Once the new engine works, `~/nemochonk` and `~/models/NemoChonk-Nano-95B-A7B-Preview` are no longer used.

## Speed or fidelity

Upstream's defaults, except for the first row. Set these in `.env`, then `make up`:

| Setting | Here | Effect (upstream's numbers) |
|---|---|---|
| `Q2_HEAD` | `0` | Upstream uses `1`: a 2-bit copy of the output head picks the candidates and the 8-bit head scores them. About 5% faster; off here to keep every weight at 4 bits or more. Run `make prepare` after turning it on |
| `TOPK` | `adaptive` | 6-10 experts per token. `full` always uses 10, as the model was trained, about 10% slower |
| `TRUNK` | `nvfp4` | `mixed` keeps ten blocks in FP8: less drift, 7-9% slower with one user |

## Clients

- `reasoning_effort` accepts only `low`, `high` (the default) and `max`; reasoning can't be switched off. `low` answers soonest.
- The engine rejects `chat_template_kwargs`, so LiteLLM drops it.

## How it relates to upstream

`upstream/` is a pinned submodule and is never edited. `scripts/resolve.sh` runs upstream's `start.sh` against a stand-in `docker` and takes the image, environment, mounts and engine command from its `docker run`. `make prepare` runs upstream's `build.sh` in a copy (`.generated/build/`), and checks the weights against `scripts/weights.sha256`. The image tag is a hash of the build inputs, so `make check` asks for a rebuild when they change.

Every variable upstream's `start.sh` reads works in `.env`, except `PORT` (use `HOST_PORT`). `make update` bumps the submodule and verifies the resolver still fits; `./test-resolve.sh` covers it. Benchmarks are in [`upstream/README.md`](upstream/README.md).
