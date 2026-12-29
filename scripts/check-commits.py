#!/usr/bin/env python3
"""Check new commits with scripts/check-commits.py BASE..HEAD, or the proposed commit in commit-msg."""
import re
import subprocess
import sys
from pathlib import Path

CAMPAIGNS = "models/random_tests.blood"


def git(*args):
    return subprocess.check_output(["git", *args])


def attribution(line):
    line = line.strip().lower()
    if re.match(rb"[^a-z0-9]*(?:co[- ]?authored[- ]by\s*:|generated (?:by|with) )", line):
        return True
    key, colon, _ = line.partition(b":")
    if not colon or b" " in key.strip():
        return False
    words = re.split(rb"[-_.]+", key.strip())
    markers = {b"agent", b"tool", b"ai", b"model", b"generated", b"assisted",
               b"authored", b"assistant", b"bot", b"llm", b"session"}
    return (not markers.isdisjoint(words) or words[-1] == b"with" or
            words[-2:] in ([b"created", b"by"], [b"written", b"by"], [b"produced", b"by"]))


def check(where, message, paths):
    if any(attribution(line) for line in message.splitlines()):
        sys.exit(f"{where}: remove the attribution trailer")
    if any(p.rsplit(b"/", 1)[-1] == b"HANDOFF.md" for p in paths.split(b"\0")):
        sys.exit(f"{where}: HANDOFF.md must stay out of commits")


def totals(revision):
    source = git("show", f"{revision}:{CAMPAIGNS}")
    source = re.sub(rb'"(?:\\.|[^"\\])*"|//[^\n]*', b"", source)
    rows = re.findall(rb"\bcampaign\s*\(\s*[\d_]+\s*,\s*(?:true|false)\s*,"
                      rb"\s*([\d_]+)\s*,\s*([\d_]+)\s*,\s*([\d_]+)\s*,?\s*\)", source)
    if len(rows) != 4:
        sys.exit(f"{revision}: expected four campaign totals in {CAMPAIGNS}")
    return [tuple(map(int, row)) for row in rows]


def history(base, tip):
    base, tip = (git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip().decode()
                 for ref in (base, tip))
    if subprocess.call(["git", "merge-base", "--is-ancestor", base, tip]):
        sys.exit("base must be an ancestor of the tip")
    for commit in git("rev-list", f"{base}..{tip}").decode().splitlines():
        check(commit[:12], git("show", "-s", "--format=%B", commit),
              git("ls-tree", "-rz", "--full-tree", "--name-only", commit))
    if git("diff", "--name-only", base, tip, "--", ":/" + CAMPAIGNS) and totals(base) != totals(tip):
        proof = git("diff", "--no-renames", "--diff-filter=AM", "--numstat", base, tip,
                    "--", ":(top,glob)docs/blood_upgrade_*.md")
        if not re.search(rb"^[1-9]\d*\t", proof, re.M):
            sys.exit("changed campaign totals need a replay in docs/blood_upgrade_*.md in this range")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--message":
        check("index", Path(sys.argv[2]).read_bytes(), git("ls-files", "-z", "--cached"))
    elif len(sys.argv) == 2 and sys.argv[1].count("..") == 1:
        history(*sys.argv[1].split(".."))
    else:
        sys.exit(__doc__)
