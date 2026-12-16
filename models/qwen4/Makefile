.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash
.SHELLFLAGS := -e -o pipefail -c
.SUFFIXES:

SERVICE := qwen4
# Seconds `make up` waits for the model to load and /health to answer.
WAIT ?= 900

.PHONY: help check up down logs status smoke

help:  ## Show this help.
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z_-]+:.*##/{printf "  \033[36m%-10s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)
	@echo
	@echo "Settings: .env (optional) — see .env.example"

check:  ## Pre-flight: docker, network, image, checkpoint, drafter.
	@docker info >/dev/null 2>&1 || { echo "check: cannot talk to the docker daemon" >&2; exit 1; }
	@docker network inspect traefik >/dev/null 2>&1 || { echo "check: network 'traefik' is missing: bring up traefik/ first" >&2; exit 1; }
	@set -a; [[ -f .env ]] && . ./.env; set +a; \
	  img="$${TF_IMAGE:-tensorfold:source}"; cache="$${HF_CACHE:-$$HOME/.cache/huggingface}"; \
	  docker image inspect "$$img" >/dev/null 2>&1 || { echo "check: image $$img is missing (built by dgx-hub's scripts/rebuild.sh)" >&2; exit 1; }; \
	  for r in "$${MODEL_REPO:-Qwen--Qwen4-35B-A3B-FP8}" "$${DRAFTER_REPO:-RadixArk--Qwen4-35B-A3B-Dflash2}"; do \
	    ls "$$cache"/hub/models--$$r/snapshots/*/config.json >/dev/null 2>&1 || { echo "check: $$r not found in $$cache/hub" >&2; exit 1; }; \
	  done; echo "check: ok"
	@if [[ -n "$$(docker ps --filter name='^qwen38$$' -q)" ]]; then echo "check: qwen38 is running and shares the GPU memory: make down engine=qwen38 from the repo root" >&2; exit 1; fi

up: check  ## Start the engine and wait until /health answers.
	docker compose up -d --wait --wait-timeout $(WAIT)

down:  ## Stop the engine and free its GPU memory.
	docker compose down

logs:  ## Follow the engine log.
	docker logs -f --tail 100 $(SERVICE)

status:  ## Container state and /health.
	@docker ps -a --filter name='^$(SERVICE)$$' --format '{{.Names}}  {{.Status}}'
	@set -a; [[ -f .env ]] && . ./.env; set +a; curl -fsS --max-time 5 "http://127.0.0.1:$${HOST_PORT:-8891}/health" && echo || echo "not answering on the loopback port"

smoke:  ## One chat completion through the loopback port.
	@set -a; [[ -f .env ]] && . ./.env; set +a; \
	curl -fsS --max-time 180 "http://127.0.0.1:$${HOST_PORT:-8891}/v1/chat/completions" -H 'Content-Type: application/json' \
	    -d '{"model":"'"$${SERVED_NAME:-Qwen4-35B-FP8}"'","max_tokens":32,"temperature":0,"messages":[{"role":"user","content":"Reply with OK."}]}' \
	    | python3 -c 'import json,sys; r=json.load(sys.stdin); print(repr(r["choices"][0]["message"]["content"]), r["usage"]["completion_tokens"], "tokens")'
