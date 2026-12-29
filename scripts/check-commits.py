#!/usr/bin/env python3
"""Check new commits with scripts/check-commits.py BASE..HEAD, or the proposed commit in commit-msg."""
import re
import subprocess
import sys
from pathlib import Path

CAMPAIGNS = "models/random_tests.blood"
REJECTED_TOOLS = Path(__file__).resolve().parent / "fixtures" / "rejected-tools.txt"
TOOL_KEYS = set(REJECTED_TOOLS.read_bytes().lower().split())


def git(*args):
    return subprocess.check_output(["git", *args])


def attribution(message):
    # Git knows which paragraph is the trailer block. A subject like
    # "Model: fix the scheduler" is ordinary prose, not a trailer.
    if re.search(rb"^[^a-z0-9\n]*(?:co[- ]?author(?:ed)?(?:[- ]by)?[ \t]*:|generated (?:by|with) )",
                 message, re.I | re.M):
        return True
    trailers = subprocess.check_output(["git", "interpret-trailers", "--parse", "--no-divider"], input=message)
    markers = {b"agent", b"tool", b"ai", b"model", b"generated", b"assisted",
               b"authored", b"assistant", b"bot", b"llm", b"session"} | TOOL_KEYS
    for line in trailers.splitlines():
        key = line.partition(b":")[0].strip().lower()
        words = re.split(rb"[-_.]+", key)
        if not markers.isdisjoint(words) or re.fullmatch(
                rb"(?:created|written|produced|made|built|developed|coded|implemented)[-_.](?:by|with)", key):
            return True
    return False


def check(where, message, paths):
    if attribution(message):
        sys.exit(f"{where}: remove the attribution trailer")
    if any(p.rsplit(b"/", 1)[-1] == b"HANDOFF.md" for p in paths.split(b"\0")):
        sys.exit(f"{where}: HANDOFF.md must stay out of commits")


def totals(blob):
    if blob is None:
        return None
    source = git("cat-file", "blob", blob)
    source = re.sub(rb'"(?:\\.|[^"\\])*"|//[^\n]*', b"", source)
    rows = re.findall(rb"\bcampaign\s*\(\s*([\d_]+)\s*,\s*(true|false)\s*,"
                      rb"\s*([\d_]+)\s*,\s*([\d_]+)\s*,\s*([\d_]+)\s*,?\s*\)", source)
    counts = {(int(seed), ascending): tuple(map(int, row)) for seed, ascending, *row in rows}
    if len(rows) != 4 or len(counts) != 4:
        sys.exit(f"{blob}: expected four distinct campaign totals in {CAMPAIGNS}")
    return counts


def campaign_blob(commit):
    entry = git("ls-tree", "--full-tree", commit, "--", CAMPAIGNS)
    return entry.split()[2].decode() if entry else None


def history(base, tip):
    base, tip = (git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip().decode()
                 for ref in (base, tip))
    if subprocess.call(["git", "merge-base", "--is-ancestor", base, tip]):
        sys.exit("base must be an ancestor of the tip")
    original = campaign_blob(base)
    blobs = set()
    for commit in git("rev-list", f"{base}..{tip}").decode().splitlines():
        check(commit[:12], git("show", "-s", "--format=%B", commit),
              git("ls-tree", "-rz", "--full-tree", "--name-only", commit))
        blobs.add(campaign_blob(commit))
    # Include reverted changes and merged side branches. Parse each distinct blob once.
    blobs.discard(original)
    baseline = totals(original) if blobs else None
    changed = False
    for blob in blobs:
        if blob is None:
            sys.exit(f"missing {CAMPAIGNS} in the range")
        if totals(blob) != baseline:
            changed = True
    if changed:
        proof = git("diff", "--no-renames", "--diff-filter=AM", "--numstat", base, tip,
                    "--", ":(top,glob)docs/blood_upgrade_*.md")
        if not re.search(rb"^[1-9]\d*\t", proof, re.M):
            sys.exit("changed campaign totals need a replay in docs/blood_upgrade_*.md in this range")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--message":
        message = subprocess.check_output(["git", "stripspace", "--strip-comments"],
                                          input=Path(sys.argv[2]).read_bytes())
        check("index", message, git("ls-files", "-z", "--cached"))
    elif len(sys.argv) == 2 and sys.argv[1].count("..") == 1:
        history(*sys.argv[1].split(".."))
    else:
        sys.exit(__doc__)
