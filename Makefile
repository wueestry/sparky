.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash
.SHELLFLAGS := -e -o pipefail -c
.SUFFIXES:

# Top-level control for the LLM services. Acts on ONE service at a time —
# it never stops the others, so e.g. bringing the Qwen engine up leaves the
# gateway alone.
#
# Run from the directory that holds the stack subdirs: the repo root, or
# <repo> on the host (where models/, litellm/, … are siblings; /opt on spark-1822).
# Override ROOT if they live elsewhere.
#
# GPU note: qwen3.8-flash-next (~90 GiB: weights + KV pool + reserve) claims unified memory
# eagerly, so it can't share the GB10 with another eager engine added under
# models/. litellm uses no GPU. Managing that trade-off is left
# to you — `make down engine=<other>` first when needed.
ROOT ?= .

# Services this Makefile knows about. qwen3.8-flash-next lives under models/ (one
# subfolder per model); litellm is the gateway in front of them. open-webui is
# parked (see open-webui/README.md) and deliberately not listed.
ENGINES := qwen3.8-flash-next qwen4-35b-a3b glm-5.3-flash mistral5-nemochonk-nano litellm traefik

# The shared Docker network the stacks join (all declare it external).
NETWORK := sparky

.PHONY: help up down

help:  ## Show this help.
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z_-]+:.*##/{printf "  \033[36m%-10s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)
	@echo
	@echo "Services: $(ENGINES)"
	@echo "  make up engine=qwen3.8-flash-next               — Qwen3.8 Flash Next (models/qwen3.8-flash-next; first: make prepare there)"
	@echo "  make up engine=qwen4-35b-a3b                — Qwen4-35B-A3B FP8 (models/qwen4-35b-a3b; shares the GPU with qwen3.8-flash-next)"
	@echo "  make up engine=glm-5.3-flash        — GLM-5.3-Flash (models/glm-5.3-flash; shares the GPU with the other engines)"
	@echo "  make up engine=mistral5-nemochonk-nano  — Mistral 5 Nano (models/mistral5-nemochonk-nano; shares the GPU with the other engines)"
	@echo "  make up engine=litellm              — the LiteLLM gateway"
	@echo "  make up engine=traefik              — HTTPS for NetBird clients (Let's Encrypt)"
	@echo "  make down engine=qwen3.8-flash-next             — stop just that service (frees the GPU memory)"
	@echo
	@echo "What's running: docker ps -a   |   what's on the GPU: nvidia-smi"

up:  ## Start one service. Usage: make up engine=<name>
	@docker network inspect $(NETWORK) >/dev/null 2>&1 || docker network create $(NETWORK) >/dev/null
	@case "$(engine)" in \
	    qwen3.8-flash-next) \
	        $(MAKE) -C "$(ROOT)/models/qwen3.8-flash-next" up ;; \
	    qwen4-35b-a3b) \
	        $(MAKE) -C "$(ROOT)/models/qwen4-35b-a3b" up ;; \
	    glm-5.3-flash) \
	        $(MAKE) -C "$(ROOT)/models/glm-5.3-flash" up ;; \
	    mistral5-nemochonk-nano) \
	        $(MAKE) -C "$(ROOT)/models/mistral5-nemochonk-nano" up ;; \
	    litellm) \
	        $(MAKE) -C "$(ROOT)/litellm" up ;; \
	    traefik) \
	        ( cd "$(ROOT)/traefik" && docker compose up -d ) ;; \
	    "") \
	        echo "usage: make up engine=<name>" >&2; \
	        echo "engines: $(ENGINES)" >&2; exit 64 ;; \
	    *) \
	        echo "unknown engine: $(engine)" >&2; \
	        echo "engines: $(ENGINES)" >&2; exit 64 ;; \
	esac

down:  ## Stop one service (leaves the others running). Usage: make down engine=<name>
	@case "$(engine)" in \
	    qwen3.8-flash-next|qwen4-35b-a3b|glm-5.3-flash|mistral5-nemochonk-nano|litellm|traefik) \
	        if [[ "$$(docker inspect -f '{{.State.Running}}' "$(engine)" 2>/dev/null)" == "true" ]]; then \
	            echo "→ stopping $(engine)"; docker stop "$(engine)" >/dev/null; \
	        else \
	            echo "$(engine) is not running"; \
	        fi; \
	        $(MAKE) --no-print-directory -C "$(ROOT)/litellm" sync ;; \
	    "") \
	        echo "usage: make down engine=<name>" >&2; \
	        echo "engines: $(ENGINES)" >&2; exit 64 ;; \
	    *) \
	        echo "unknown engine: $(engine)" >&2; \
	        echo "engines: $(ENGINES)" >&2; exit 64 ;; \
	esac
