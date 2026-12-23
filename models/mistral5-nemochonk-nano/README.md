# mistral5-nemochonk-nano

[Mistral 5 Nano](https://huggingface.co/mistralai/NemoChonk-Nano-95B-A7B-Preview) (NemoChonk 95B-A7B) on [MiaAI-Lab's nemochonk-engine](https://github.com/MiaAI-Lab/NemoChonk-Nano-Mistral-5-Nano-DGX-RTX-Spark), a C++/CUDA engine written for this model, on one DGX Spark. OpenAI-compatible API, vision, tool calls, reasoning.

It is reached through [`litellm/`](../../litellm/) as model `mistral5-nemochonk-nano` (the engine calls it `nemochonk`). The engine has no auth; for debugging it listens on `127.0.0.1:8893`.

**Licence:** the engine is Apache-2.0; the model is under the Mistral 5 Ecosystem Open-Weight License.

| | |
|---|---|
| Container | `mistral5-nemochonk-nano` (on the `sparky` network, port 8000) |
| Precision | Routed experts MXFP4 as released; trunk and output head quantized to 8 bits at load |
| Context | 524,288 tokens, 8 streams (`MAX_SEQ_LEN` up to 1,048,576) |
| Memory | About 95 GiB free to start. **Run it alone**: `make up` refuses beside another engine |
| Disk | Checkpoint (~63 GB) in `~/models/NemoChonk-Nano-95B-A7B-Preview` |
| Start | Under 2 minutes measured here (upstream reports about 17 for a cold start): weights are quantized at every start |
| Restart policy | `no`: start it deliberately |

## Setup

Needs the internet (`make -C ../../firewall disable MINUTES=180` if the firewall is on) and the `hf` CLI.

```bash
git submodule sync models/mistral5-nemochonk-nano/upstream   # the URL changed
git submodule update --init models/mistral5-nemochonk-nano/upstream
cd models/mistral5-nemochonk-nano
make prepare                # downloads the checkpoint, builds the image
make up                     # pre-flight checks, then waits for /health
make smoke
```

`make status`, `make logs` and `make down` work as in the other stacks. From the repo root: `make up engine=mistral5-nemochonk-nano`.

Stop the old engine with `make down` **before** pulling. A `.env` from the previous recipe should be replaced with `.env.example`; the NVFP4 checkpoint is no longer used.

## Abliterated weights

The engine reads any checkpoint in Mistral's format (`params.json`, `tekken.json`, four `consolidated-*.safetensors`). Set `ABLIT=1` for [Blackfrost's "Derisked" checkpoint](https://huggingface.co/Blackfrost-Research/NemoChonk-Nano-95B-A7B-Preview-Derisked), or `MODEL_DIR` for another one, then `make prepare up`. Derisked has the same 60,861 tensor names, types and shapes as Mistral's. It removes many refusals, not all. It has not been run on this engine here.

## Clients

- `tool_choice` may only be omitted or `auto`, and `response_format` only `text`. The engine answers anything else with HTTP 400: no forced tool calls, no JSON mode.
- `reasoning_effort`: `low`, `high` (default) or `max`; other values are mapped to one of these.
- LiteLLM sends `max_tokens: 32768` unless the request sets it; the engine alone would stop at 2,048.

## How it relates to upstream

`upstream/` is a pinned submodule and is never edited. `make prepare` builds its `docker/Dockerfile`; `docker-compose.yml` runs that image on the `sparky` network (upstream's `docker/start.sh` uses the host network, so it is not used). The image tag is the upstream commit. The draft head sidecar is written to `.generated/state/`, so the checkpoint is mounted read-only. `make update` bumps the submodule; `./test-resolve.sh` checks the assumptions. Benchmarks are in [`upstream/README.md`](upstream/README.md).
