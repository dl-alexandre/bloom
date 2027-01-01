#!/usr/bin/env python3
"""Run before collecting a table. Keep stdout with the results and stop on error."""
import os
import re
import sys


def setting(suffix, default):
    """Prefer the new spelling even when its value is empty."""
    return os.environ.get("BLEAM_" + suffix, os.environ.get("BLOOM_" + suffix, default))


def gate(mixed=False):
    label = setting("EXPERIMENT", "")
    if label and not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", label):
        sys.exit("Use a single word for BLEAM_EXPERIMENT")
    if setting("JIT", "off") != "off" and not label:
        sys.exit("A gate needs BLEAM_JIT off or unset. For an experiment set BLEAM_EXPERIMENT to its label.")
    if mixed and not label:
        label = "mixed-modes"
    if not label:
        return ""
    header = "# EXPERIMENT " + label + "\n"
    print(header, end="", flush=True)
    return header


if __name__ == "__main__":
    gate(mixed=sys.argv[1:] == ["--mixed"])
