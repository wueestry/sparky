# mistral5-nemochonk-nano

[Mistral 5 Nano](https://huggingface.co/mistralai/NemoChonk-Nano-95B-A7B-Preview) (NemoChonk 95B-A7B) on Mistral's vLLM fork with the sm_121 patches of [tonyd2wild's recipe](https://github.com/tonyd2wild/Mistral5-NemoChonk-Nano-DGX-Spark), on one DGX Spark. OpenAI-compatible API, up to 1,048,576 tokens of context, 16 streams, vision, tool calls, reasoning. The default variant (`E32`) quantizes part of the model to INT4 while loading.

It is reached through [`litellm/`](../../litellm/) as model `mistral5-nemochonk-nano` (the engine calls it `nemochonk-nano`). The engine has no auth; for debugging it listens on `127.0.0.1:8893`.

**Licence:** the model is under the Mistral 5 Ecosystem Open-Weight License.

| | |
|---|---|
| Container | `mistral5-nemochonk-nano` (on the `sparky` network, port 8000) |
| Memory | About 100 GiB free to start. **Run it alone**: `make up` refuses beside another engine |
| Disk | Weights (63 GB) in `~/models/NemoChonk-Nano-95B-A7B-Preview`; fork and venv in `~/nemochonk`; image `vllm/vllm-omni` (about 24 GB compressed) |
| Restart policy | `no`: start it deliberately |

## Setup

Needs the internet (`make -C ../../firewall disable MINUTES=120` if the firewall is on) and the `hf` CLI.

```bash
git submodule update --init models/mistral5-nemochonk-nano/upstream   # once, after cloning
cd models/mistral5-nemochonk-nano
make prepare                # downloads the weights, installs the fork (nothing is compiled)
make down -C ../qwen3.8-flash-next   # free the GPU first
make up                     # pre-flight checks, then waits for /health
make smoke
```

`make status`, `make logs` and `make down` work as in the other stacks. From the repo root: `make up engine=mistral5-nemochonk-nano`.

## Clients

- `reasoning_effort` accepts only `low`, `high` and `max`; reasoning can't be switched off.
- The engine rejects `chat_template_kwargs`, so LiteLLM drops it.

## How it relates to upstream

`upstream/` is a pinned submodule and is never edited. Upstream keeps an idle container and starts `scripts/serve.sh` inside it; here `serve.sh` is the container's own process. `scripts/resolve.sh` gets its environment by running upstream's `start.sh` against a stand-in `docker`. `make prepare` runs upstream's `install.sh` in a temporary container, which is removed afterwards.

Every variable upstream's `start.sh` reads works in `.env`. `make update` bumps the submodule and verifies the resolver still fits; `./test-resolve.sh` covers it. Benchmarks are in [`upstream/README.md`](upstream/README.md).
