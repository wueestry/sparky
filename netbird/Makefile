.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash
.SHELLFLAGS := -e -o pipefail -c
.SUFFIXES:

# NetBird runs as a host service (the `netbird` daemon from NetBird's package,
# kernel WireGuard, root, interface wt0) — not as a container. Unlike Tailscale
# it has no "serve": peers reach LiteLLM through traefik/ on :443, and what
# they may reach is decided by the access-control policies in the dashboard.

-include .env
NB_HOSTNAME       ?= spark-1822
NB_MANAGEMENT_URL ?=
NB_UP_ARGS        ?=

.PHONY: help check install up down status logs

help:  ## Show this help.
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z_-]+:.*##/{printf "  \033[36m%-10s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)
	@echo
	@echo "First time: make check → make install → cp .env.example .env → make up   (README has the details)"

check:  ## Is netbird installed and is its daemon running?
	@command -v netbird >/dev/null || { echo "netbird is not installed: https://docs.netbird.io/how-to/installation#ubuntu" >&2; exit 1; }
	@netbird version
	@systemctl is-active --quiet netbird || { echo "the netbird daemon is not running: run 'make install'" >&2; exit 1; }
	@echo "ok: netbird is installed and its daemon is running"

install:  ## Install and start the netbird system service (idempotent).
	@systemctl is-active --quiet netbird || { sudo netbird service install 2>/dev/null || true; sudo netbird service start; }
	sudo systemctl enable netbird
	@echo "installed. log in with: make up"

up:  ## Log this host into NetBird (interactive; prints a URL). Settings come from .env.
	sudo netbird up --hostname=$(NB_HOSTNAME) --disable-dns \
	    $(if $(NB_MANAGEMENT_URL),--management-url=$(NB_MANAGEMENT_URL)) $(NB_UP_ARGS)

down:  ## Disconnect from NetBird (the daemon keeps running).
	sudo netbird down

status:  ## Peer status: connection, NetBird IP, peers.
	@sudo netbird status

logs:  ## Journal of the netbird daemon.
	journalctl -u netbird --no-pager -n 50
