.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash
.SHELLFLAGS := -e -o pipefail -c
.SUFFIXES:

PRICES_URL := https://raw.githubusercontent.com/BerriAI/litellm/refs/heads/main/model_prices_and_context_window.json
PRICES := .cache/model_prices_and_context_window.json

.PHONY: help up sync prices config test

help:  ## Show this help.
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z_-]+:.*##/{printf "  \033[36m%-8s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)

up: sync  ## Start the gateway, serving the engines that are running.
	docker compose up -d

sync:  ## Rewrite active.yaml from the running engines; restart litellm if it changed.
	@before=$$(cat active.yaml 2>/dev/null || true); \
	running=$$(docker ps --format '{{.Names}}'); \
	./active-config.py $$running; \
	if [[ "$$before" != "$$(cat active.yaml)" ]] && grep -qx litellm <<<"$$running"; then \
	    echo "→ model list changed: restarting litellm"; docker restart litellm >/dev/null; \
	fi

prices:  ## Download LiteLLM's price list (needs the internet: `make -C ../firewall disable` first).
	@mkdir -p .cache
	curl -fsSL --max-time 120 -o $(PRICES).tmp $(PRICES_URL)
	@python3 -c 'import json,sys; json.load(open(sys.argv[1]))' $(PRICES).tmp
	mv $(PRICES).tmp $(PRICES)

$(PRICES):
	@$(MAKE) --no-print-directory prices

config: $(PRICES)  ## Regenerate config.yaml from the stacks under ../models (run `make env` there first). REFRESH=1 re-downloads the prices.
	@$(if $(REFRESH),$(MAKE) --no-print-directory prices)
	./gen-config.py --prices $(PRICES)
	@echo "→ review: git diff config.yaml; then: make sync"

test:  ## Unit tests for the generator.
	python3 -m unittest -q test_gen_config test_active_config
