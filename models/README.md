# models/

One subfolder per served model. Each is a self-contained Compose stack that:

- joins the shared `sparky` Docker network and listens there with no route out of the host, so the only public door is [`litellm/`](../litellm/);
- is started and stopped on its own (`make up` / `make down` inside the folder, or `make up engine=<name>` from the repo root);
- is picked up by [`litellm/`](../litellm/) from its own resolved config (`make config` there), which is how clients reach it.

| Folder | Model | Source |
|---|---|---|
| [`qwen3.8-flash-next/`](qwen3.8-flash-next/) | Qwen3.8 Flash Next (NVIDIA FP4 QAD) on TensorFold, one GPU | [wueestry/qwen3.8-flash-next-single-dgx-spark-tensorfold-looped](https://github.com/wueestry/qwen3.8-flash-next-single-dgx-spark-tensorfold-looped) (fork of MiaAI-Lab's recipe), vendored as a git submodule |
| [`glm-5.3-flash/`](glm-5.3-flash/) | GLM-5.3-Flash (EXL3 2.5bpw) with the DFlash2 drafter on TensorFold, one GPU, 4 streams | [MiaAI-Lab/GLM-5.3-Flash-1210-DGX-Spark](https://github.com/MiaAI-Lab/GLM-5.3-Flash-1210-DGX-Spark), vendored as a git submodule |
| [`mistral5-nemochonk-nano/`](mistral5-nemochonk-nano/) | Mistral 5 Nano (NemoChonk 95B-A7B) on MiaAI-Lab's nemochonk-engine (`ABLIT=1`: abliterated), one GPU, 8 streams | [MiaAI-Lab/NemoChonk-Nano-Mistral-5-Nano-DGX-RTX-Spark](https://github.com/MiaAI-Lab/NemoChonk-Nano-Mistral-5-Nano-DGX-RTX-Spark), vendored as a git submodule |
| [`qwen4-35b-a3b/`](qwen4-35b-a3b/) | Qwen4-35B-A3B FP8 with the DFlash2 drafter on TensorFold, one GPU, 16 streams | [MiaAI-Lab/Qwen4-35B-FP8-DGX-Spark](https://github.com/MiaAI-Lab/Qwen4-35B-FP8-DGX-Spark), vendored as a git submodule |

## Adding a model

1. Create `models/<name>/`. If the model comes from an upstream recipe repo, add it as a submodule at `models/<name>/upstream` and keep it unpatched; put everything this host needs in files beside it (see `qwen3.8-flash-next/` for the pattern: upstream decides *what* runs, the compose file decides *how* it runs on rootless Docker).
2. Give the container a short, unique name (`container_name: <name>`), join the `sparky` network, bind any debug port to `127.0.0.1` only.
3. Run `make env` in the new folder, add an entry to `litellm/models.json` only if it needs one (a client-facing `name`, a `price_as` mapping when its served name is not in LiteLLM's price list, extra parameters), then `make config sync` in `litellm/`. The generator needs `.generated/compose.env` with `TF_SERVED_NAME` and `TF_PORT` and a `container_name` in the compose file.
4. Add the folder to the table above and to the top-level `Makefile`'s `ENGINES` list.

GPU memory is shared by everything: these engines claim it eagerly, so stop the other one first (`make down engine=<other>` from the repo root). On the GB10, exhausting unified memory can hang the host rather than fail cleanly.
