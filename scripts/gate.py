#!/usr/bin/env python3
"""Run before collecting a table. Keep stdout with the results and stop on error."""
import os
import re
import sys


def gate(mixed=False):
    label = os.environ.get("BLOOM_EXPERIMENT", "")
    if label and not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", label):
        sys.exit("Use a single word for BLOOM_EXPERIMENT")
    if os.environ.get("BLOOM_JIT", "off") != "off" and not label:
        sys.exit("A gate needs BLOOM_JIT off or unset. For an experiment set BLOOM_EXPERIMENT to its label.")
    if mixed and not label:
        label = "mixed-modes"
    if not label:
        return ""
    header = "# EXPERIMENT " + label + "\n"
    print(header, end="", flush=True)
    return header


if __name__ == "__main__":
    gate(mixed=sys.argv[1:] == ["--mixed"])
