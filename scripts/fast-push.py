#!/usr/bin/env python3
"""Verify exactly one reviewed update to main on the pre-push input stream."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parent
MAIN = "refs/heads/main"


def require(condition, reason):
    if not condition:
        raise SystemExit("fast push refused: " + reason)


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def counts(n):
    return dict(passed=n, total=n, failed=0, skipped=0)


def verify(folder, seal, tip, tree, profiles):
    # The manifest digest comes from a trusted review outside the checkout.
    # Never run a verifier chosen by a proposed commit or an unpinned receipt.
    require(folder.is_absolute() and folder.is_dir(), "runner directory")
    require(re.fullmatch("[0-9a-f]{64}", seal), "manifest digest")
    require((folder / "READY").read_text() == seal + "  SHA256SUMS\n", "READY")
    manifest = (folder / "SHA256SUMS").read_bytes()
    require(hashlib.sha256(manifest).hexdigest() == seal, "unreviewed manifest")
    paths = set()
    for entry in manifest.decode().splitlines():
        digest, sep, name = entry.partition("  ")
        path = Path(name)
        require(sep and re.fullmatch("[0-9a-f]{64}", digest) and not path.is_absolute()
                and ".." not in path.parts and path not in paths, "invalid manifest entry")
        paths.add(path)
    for name in ("receipt.json", "verify.py", "correct.py", "seed/measure.py"):
        require(Path(name) in paths, "unsealed " + name)
    subprocess.run(["sha256sum", "--quiet", "-c", "--strict", "SHA256SUMS"], cwd=folder, check=True)
    result = json.loads((folder / "receipt.json").read_bytes())
    expected = dict(commit=tip, tree=tree, jit="off", otp="29.1.2", blood="0.0.30",
                    generic=dict(**counts(312), repeats=1))
    require(isinstance(profiles, dict) and set(profiles) == {"dev"}, "development profile required")
    require(type(profiles["dev"]) is int and profiles["dev"] > 0, "development count")
    expected["dev"] = counts(profiles["dev"])
    require(json.dumps(result, sort_keys=True) == json.dumps(expected, sort_keys=True),
            "receipt identity, mode, versions, counts or profiles")
    # Load the sealed helper directly. Do not import local packages or cached bytecode.
    program = """
import sys, types
helper = sys.modules['correct'] = types.ModuleType('correct')
exec(compile(open('correct.py','rb').read(), 'correct.py', 'exec'), vars(helper))
sys.argv = ['verify.py']
exec(compile(open('verify.py','rb').read(), 'verify.py', 'exec'), {'__name__':'__main__', '__file__':'verify.py'})
"""
    subprocess.run([sys.executable, "-I", "-B", "-c", program], cwd=folder, check=True,
                   env={"PATH": os.environ["PATH"]})
    print("fast push verified", json.dumps(result, sort_keys=True), flush=True)


def main():
    os.environ["GIT_NO_REPLACE_OBJECTS"] = "1"
    require(sys.argv[1:] == ["origin"], "use origin")
    updates = [line.split() for line in sys.stdin]
    require(len(updates) == 1 and len(updates[0]) == 4, "one update required")
    (source, tip, target, base), = updates
    require(target == MAIN and source != "(delete)", "only main")
    for oid in (base, tip):
        require(re.fullmatch("[0-9a-f]{40}", oid) and git("cat-file", "-t", oid) == "commit",
                "existing commit required")
    require(tip != base and tip == git("rev-parse", "HEAD"), "push the checked out tip")
    require(base == git("rev-parse", "refs/remotes/origin/main"), "fetch origin/main")
    subprocess.run([sys.executable, "-I", str(HERE / "check-commits.py"), base + ".." + tip], check=True)
    tree = git("rev-parse", tip + "^{tree}")
    review = Path(git("rev-parse", "--git-path", "bleam-fast")) / (tip + ".json")
    require(review.is_file(), "missing private range review")
    record = json.loads(review.read_text())
    require(record["base"] == base and record["reviewed"] is True, "unreviewed range")
    verify(Path(record["folder"]), record["seal"], tip, tree, record["profiles"])


if __name__ == "__main__":
    try:
        main()
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"fast push refused: {error}")
