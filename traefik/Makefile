.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash
.SHELLFLAGS := -e -o pipefail -c
.SUFFIXES:

HOST_NAME = $(shell sed -n 's/^LITELLM_HOST=//p' .env 2>/dev/null)
UNITS := sparky-cert-renew.service sparky-cert-renew.timer

.PHONY: help up cert install uninstall renew logs test

help:  ## Show this help.
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z_-]+:.*##/{printf "  \033[36m%-10s\033[0m %s\n",$$1,$$2}' $(MAKEFILE_LIST)

up:  ## Start Traefik (the first start requests the certificate: needs the internet).
	docker compose up -d

cert:  ## Show the certificate being served.
	@openssl s_client -connect 127.0.0.1:443 -servername "$(HOST_NAME)" </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer -enddate -ext subjectAltName

install:  ## Install the daily renewal timer (run as the user that owns rootless Docker).
	@[[ -n "$(HOST_NAME)" ]] || { echo "set LITELLM_HOST in .env first" >&2; exit 1; }
	@[[ $$EUID -ne 0 ]] || { echo "run as the Docker user, not root" >&2; exit 1; }
	printf 'LITELLM_HOST=%s\nDOCKER_USER=%s\n' "$(HOST_NAME)" "$$(id -un)" | sudo tee /etc/sparky-cert-renew.env >/dev/null
	sudo install -m 755 sparky-cert-renew /usr/local/bin/sparky-cert-renew
	sudo install -m 644 $(UNITS) /etc/systemd/system/
	sudo systemctl daemon-reload
	sudo systemctl enable --now sparky-cert-renew.timer

uninstall:  ## Remove the renewal timer.
	-sudo systemctl disable --now sparky-cert-renew.timer
	sudo rm -f /usr/local/bin/sparky-cert-renew /etc/sparky-cert-renew.env $(addprefix /etc/systemd/system/,$(UNITS))
	sudo systemctl daemon-reload

renew:  ## Run the renewal check now.
	sudo systemctl start sparky-cert-renew.service

logs:  ## Traefik's log and the last renewal checks.
	docker logs --tail 50 traefik
	journalctl -u sparky-cert-renew.service --no-pager -n 20

test:  ## Test the renewal script (stub firewall and docker, throwaway certificates).
	./test-renew.sh
