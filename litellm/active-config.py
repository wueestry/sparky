#!/usr/bin/env python3
"""Write active.yaml: config.yaml with only the models whose engine is running.

    active-config.py [running container name ...]

A model_list entry is kept when the host in its api_base is one of the names.
config.yaml stays the full, committed list; LiteLLM loads active.yaml.
"""
import os
import re
import sys


def active(text, running):
    head, rest = text.split("model_list:\n", 1)
    # The settings after model_list start at the first unindented line.
    end = re.search(r"^\S", rest, re.M)
    entries, settings = (rest[:end.start()], rest[end.start():]) if end else (rest, "")
    keep = []
    for block in entries.strip("\n").split("\n\n"):
        host = re.search(r"^\s*api_base:\s*\"?https?://([^:/\"\s]+)", block, re.M)
        if host and host.group(1) in running:
            keep.append(block)
    models = "model_list:\n" + "\n\n".join(keep) + "\n" if keep else "model_list: []\n"
    return head + models + "\n" + settings


def main(argv):
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(here, "config.yaml")) as f:
        text = active(f.read(), set(argv))
    # Written in place: the container bind-mounts this one file.
    with open(os.path.join(here, "active.yaml"), "w") as f:
        f.write(text)


if __name__ == "__main__":
    main(sys.argv[1:])
