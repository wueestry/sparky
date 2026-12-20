.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash
.SHELLFLAGS := -e -o pipefail -c
.SUFFIXES:
.DELETE_ON_ERROR:

SERVICE := mistral5-nemochonk-nano
COMPOSE := docker compose -f docker-compose.yml -f .generated/override.yml --env-file .generated/compose.env
# Seconds `make up` waits for the model to load and /health to answer.
WAIT ?= 1800
REF ?= origin/main

.PHONY: help init env prepare check up down logs status smoke bench update

help:  ## Show this help.
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z_-]+:.*##/{printf "  \033[36m%-10s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)
	@echo
	@echo "First time:  make prepare   (builds the image, downloads ~66 GB if missing) → make up"
	@echo "Upgrading:   make update [REF=<sha|origin/main>] → make prepare check up smoke"
	@echo "Settings:    .env (every upstream/start.sh variable works) — see .env.example"

init:  # internal: first-run .env
	@if [[ ! -f .env ]]; then \
	    echo "→ first-time setup: copying .env.example → .env"; \
	    cp .env.example .env; \
	fi
	@[[ -f upstream/start.sh ]] || { echo "upstream/ is empty: git submodule update --init models/mistral5-nemochonk-nano/upstream" >&2; exit 1; }

env: init  ## Regenerate .generated/ from upstream's own start.sh (image, engine flags and variables).
	@./scripts/resolve.sh

prepare: init  ## Download the weights and build the image (upstream's build.sh, unchanged).
	@./scripts/prepare.sh

check: env  ## Pre-flight: docker, image, weights, other engines, free memory.
	@./scripts/check.sh

up: check  ## Start the engine and wait until /health answers (5-10 minutes).
	$(COMPOSE) up -d --wait --wait-timeout $(WAIT)
	@$(MAKE) --no-print-directory -C ../../litellm sync

down:  ## Stop the engine and free its GPU memory.
	@if [[ -f .generated/compose.env ]]; then $(COMPOSE) down; else docker rm -f $(SERVICE) >/dev/null 2>&1 || true; fi
	@$(MAKE) --no-print-directory -C ../../litellm sync

logs:  ## Follow the engine log.
	docker logs -f --tail 100 $(SERVICE)

status:  ## Container state and /health.
	@docker ps -a --filter name='^$(SERVICE)$$' --format '{{.Names}}  {{.Status}}'
	@. .generated/compose.env 2>/dev/null; curl -fsS --max-time 5 "http://127.0.0.1:$${TF_HOST_PORT:-8893}/health" && echo || echo "not answering on the loopback port"

smoke:  ## One chat completion through the loopback port.
	@. .generated/compose.env; \
	curl -fsS --max-time 180 "http://127.0.0.1:$$TF_HOST_PORT/v1/chat/completions" -H 'Content-Type: application/json' \
	    -d '{"model":"'"$$TF_SERVED_NAME"'","max_tokens":512,"reasoning_effort":"low","temperature":0,"messages":[{"role":"user","content":"Reply with OK."}]}' \
	    | python3 -c 'import json,sys; r=json.load(sys.stdin); print(repr(r["choices"][0]["message"]["content"]), r["usage"]["completion_tokens"], "tokens")'

bench:  ## Decode speed with 1 and 4 users, upstream's benchmark (run it on an idle engine).
	@. .generated/compose.env; out=.generated/bench-$$(date +%Y%m%d-%H%M%S).jsonl; \
	NANO_URL="http://127.0.0.1:$$TF_HOST_PORT" python3 upstream/eval/checks.py bench > "$$out"; \
	python3 upstream/eval/benchsum.py "$$out"; echo "raw results: $$out"

update:  ## Bump upstream/ to REF (default origin/main), show what changed, verify this overlay still fits.
	@./scripts/update-upstream.sh "$(REF)"
