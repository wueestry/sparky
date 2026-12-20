#!/usr/bin/env python3
"""Generate litellm/config.yaml: one model_list entry per stack under models/.

What each entry says comes from the stack's own resolver output, so the model's
served name, port and container never get copied by hand:

    models/<stack>/.generated/compose.env   TF_SERVED_NAME, TF_PORT   (make env)
    models/<stack>/docker-compose.yml       container_name

and the prices come from LiteLLM's public price list: the cheapest entry, from
any provider, whose model name matches. Things only a person knows go in
models.json, keyed by stack:

    "name"            client-facing model name (default: served name, lowercased)
    "price_as"        model name to look the price up under, when the served name
                      is not in the list (qwen3.8-flash-next -> qwen3.8-flash);
                      false = deliberately unpriced
    "litellm_params"  extra litellm_params (timeouts, max_tokens, api_key, ...)

config.base.yaml (router/litellm/general settings) is appended unchanged.

    gen-config.py --prices model_prices_and_context_window.json [--out config.yaml]
"""
import argparse
import datetime
from decimal import Decimal
import json
import os
import re
import sys

PRICE_URL = ("https://raw.githubusercontent.com/BerriAI/litellm/refs/heads/main/"
             "model_prices_and_context_window.json")
PRICE_FIELDS = ("input_cost_per_token", "output_cost_per_token",
                "cache_read_input_token_cost", "cache_creation_input_token_cost")
DEFAULT_API_KEY = "not-needed-local-backend"  # local engines have no auth; LiteLLM wants the field


class Error(Exception):
    pass


def basename(key):
    return key.rsplit("/", 1)[-1].lower()


def cheapest(prices, name):
    """Cheapest priced entry whose model name (last path segment) equals `name`.

    Case-insensitive, any provider. Entries without an input and output price,
    and free ones (0 input), are not prices and are skipped. Cheapest = lowest
    input price, then lowest output price, then key (so the choice is stable).
    Returns (key, entry) or None.
    """
    want = name.lower()
    hits = []
    for key, entry in prices.items():
        if not isinstance(entry, dict) or basename(key) != want:
            continue
        i, o = entry.get("input_cost_per_token"), entry.get("output_cost_per_token")
        if not isinstance(i, (int, float)) or not isinstance(o, (int, float)) or i <= 0:
            continue
        hits.append(((i, o, key), key, entry))
    if not hits:
        return None
    _, key, entry = min(hits, key=lambda h: h[0])
    return key, entry, len(hits)


def read_env(path):
    out = {}
    with open(path) as f:
        for line in f:
            m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", line.rstrip("\n"))
            if m:
                out[m.group(1)] = m.group(2).strip("'\"")
    return out


def container_name(stack_dir):
    with open(os.path.join(stack_dir, "docker-compose.yml")) as f:
        m = re.search(r"^\s*container_name:\s*(\S+)", f.read(), re.M)
    if not m:
        raise Error(f"{stack_dir}/docker-compose.yml has no container_name")
    return m.group(1)


def yaml_scalar(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v) if isinstance(v, float) else str(v)
    if isinstance(v, list):
        return json.dumps(v)  # a YAML flow sequence
    s = str(v)
    return s if re.match(r"^[A-Za-z0-9_./:@+-]+$", s) and s.lower() not in ("true", "false", "null", "yes", "no") else json.dumps(s)


def fmt_price(x):
    """Plain decimal, no exponent, exact: 5.7e-08 -> 0.000000057 (a YAML float in any parser)."""
    s = format(Decimal(repr(float(x))), "f")
    return s if "." in s else s + ".0"


def entry_for(stack, stack_dir, overrides, prices):
    envp = os.path.join(stack_dir, ".generated", "compose.env")
    if not os.path.isfile(envp):
        raise Error(f"{stack}: {envp} is missing: run `make env` in models/{stack}")
    env = read_env(envp)
    for k in ("TF_SERVED_NAME", "TF_PORT"):
        if not env.get(k):
            raise Error(f"{stack}: {k} missing from {envp}")
    served, port = env["TF_SERVED_NAME"], env["TF_PORT"]
    name = overrides.get("name") or served.lower()

    params = {"model": f"hosted_vllm/{served}",
              "api_base": f"http://{container_name(stack_dir)}:{port}/v1",
              "api_key": DEFAULT_API_KEY}
    params.update(overrides.get("litellm_params", {}))

    lines = [f"  # models/{stack}",
             f"  - model_name: {yaml_scalar(name)}",
             "    litellm_params:"]
    lines += [f"      {k}: {yaml_scalar(v)}" for k, v in params.items()]

    price_as = overrides.get("price_as", None)
    if price_as is False:
        lines.insert(1, "  # (deliberately unpriced)")
        return name, "\n".join(lines), None
    candidates = [price_as] if price_as else [name, served]
    for cand in candidates:
        found = cheapest(prices, cand)
        if found:
            key, entry, n = found
            lines.insert(1, f"  # price: {key}" + (f" (cheapest of {n})" if n > 1 else ""))
            lines.append("    model_info:")
            for f_ in PRICE_FIELDS:
                if isinstance(entry.get(f_), (int, float)):
                    lines.append(f"      {f_}: {fmt_price(entry[f_])}")
            return name, "\n".join(lines), key
    raise Error(f"{stack}: no price found for {' / '.join(map(str, candidates))}: add "
                f'"price_as": "<model name in the price list>" (or false for no price) '
                f"to models.json under \"{stack}\"")


def generate(models_dir, overrides_all, prices, base_text, prices_note):
    stacks = sorted(d for d in os.listdir(models_dir)
                    if os.path.isfile(os.path.join(models_dir, d, "docker-compose.yml")))
    if not stacks:
        raise Error(f"no stacks under {models_dir}")
    unknown = set(overrides_all) - set(stacks)
    if unknown:
        raise Error(f"models.json names stacks that do not exist: {', '.join(sorted(unknown))}")
    blocks, names = [], {}
    for stack in stacks:
        name, block, _ = entry_for(stack, os.path.join(models_dir, stack),
                                   overrides_all.get(stack, {}), prices)
        if name in names:
            raise Error(f"model name {name!r} is used by both {names[name]} and {stack}")
        names[name] = stack
        blocks.append(block)
    header = ("# GENERATED by litellm/gen-config.py: do not edit. Change config.base.yaml (settings),\n"
              "# models.json (names, price mapping, extra parameters) or the stacks under models/,\n"
              "# then `make config sync` in litellm/.\n"
              f"# Prices: {prices_note}\n"
              "# Cheapest matching entry across all providers, a hypothetical hosted price\n"
              "# for spend tracking (the models run locally).\n\n")
    return header + "model_list:\n" + "\n\n".join(blocks) + "\n\n" + base_text.lstrip("\n")


def main(argv=None):
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--prices", required=True, help="model_prices_and_context_window.json")
    ap.add_argument("--models-dir", default=os.path.join(here, "..", "models"))
    ap.add_argument("--map", default=os.path.join(here, "models.json"))
    ap.add_argument("--base", default=os.path.join(here, "config.base.yaml"))
    ap.add_argument("--out", default=os.path.join(here, "config.yaml"))
    a = ap.parse_args(argv)
    try:
        with open(a.prices) as f:
            prices = json.load(f)
        with open(a.map) as f:
            overrides = json.load(f)
        with open(a.base) as f:
            base = f.read()
        day = datetime.date.fromtimestamp(os.path.getmtime(a.prices)).isoformat()
        text = generate(a.models_dir, overrides, prices, base, f"{PRICE_URL} (fetched {day})")
    except (Error, OSError, ValueError) as e:
        print(f"gen-config: {e}", file=sys.stderr)
        return 1
    with open(a.out, "w") as f:
        f.write(text)
    print(f"gen-config: wrote {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
