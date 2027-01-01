#!/usr/bin/env python3
"""Exercise the push hook with a disposable repository and synthetic evidence."""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

HOOK = Path(__file__).resolve().parent / "hooks" / "pre-push"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=work, text=True).strip()


def check(reason="", data=None):
    result = subprocess.run([HOOK, "origin"], input=update if data is None else data, cwd=work,
                            capture_output=True, text=True)
    if reason:
        if result.returncode == 0 or reason not in result.stderr:
            raise RuntimeError((reason, result))
        print("rejected", reason)
    elif result.returncode or "fast push verified" not in result.stdout:
        raise RuntimeError(result)


def seal():
    files = ["receipt.json", "correct.py", "verify.py", "seed/measure.py", "log"]
    manifest = "".join(hashlib.sha256((work / f).read_bytes()).hexdigest() + "  " + f + "\n" for f in files)
    (work / "SHA256SUMS").write_text(manifest)
    record["seal"] = hashlib.sha256(manifest.encode()).hexdigest()
    (work / "READY").write_text(record["seal"] + "  SHA256SUMS\n")
    review.write_text(json.dumps(record))


with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    git("init", "-q")
    git("config", "user.name", "Test")
    git("config", "user.email", "test@example.invalid")
    for msg in ("base", "tip"):
        git("commit", "--no-gpg-sign", "-q", "--allow-empty", "-m", msg)
    tip, base, tree = git("rev-parse", "HEAD", "HEAD^", "HEAD^{tree}").split()
    git("update-ref", "refs/remotes/origin/main", base)
    update = f"HEAD {tip} refs/heads/main {base}\n"
    check("one update", "")
    check("one update", update * 2)
    check("only main", update.replace("heads/main", "heads/other"))
    check("only main", update.replace("HEAD", "(delete)"))
    check("checked out tip", update.replace(tip, base))
    check("missing private range review")
    review = work / ".git" / "bloom-fast" / (tip + ".json")
    review.parent.mkdir()
    record = dict(base=base, reviewed=True, folder=tmp, profiles=dict(dev=1))
    unit = dict(passed=1, total=1, failed=0, skipped=0)
    receipt = dict(commit=tip, tree=tree, dev=unit, otp="29.1.2",
                   blood="0.0.30", jit="off", generic=dict(passed=312, total=312, failed=0, skipped=0, repeats=1))
    (work / "seed").mkdir()
    for filename in ("correct.py", "verify.py", "seed/measure.py", "log"):
        (work / filename).touch()
    for key, value in [("commit", base), ("tree", tip), ("jit", "on"), ("otp", "28.5"),
                       ("blood", "0.0.26"), ("blood", "0.0.27"), ("blood", "0.0.28"), ("blood", "0.0.29"),
                       ("dev", dict(unit, skipped=1)), ("dev", dict(unit, passed=0)),
                       ("dev", dict(unit, failed=1)), ("dev", dict(unit, total=2)),
                       ("generic", dict(receipt["generic"], passed=311)),
                       ("generic", dict(receipt["generic"], repeats=0)),
                       ("generic", dict(receipt["generic"], repeats=2))]:
        (work / "receipt.json").write_text(json.dumps({**receipt, key: value}))
        seal()
        check("receipt identity")
        print("  altered", key)
    (work / "receipt.json").write_text(json.dumps(receipt))
    seal()
    check()
    for profiles in ({}, {"release": 1}, {"dev": 1, "release": 1}, {"dev": 1, "tsan": 1}):
        record["profiles"] = profiles
        seal()
        check("development profile required")
    for value in (0, -1, True, "1"):
        record["profiles"] = {"dev": value}
        seal()
        check("development count")
    record["profiles"] = {"dev": 1}
    seal()
    check()
    (work / "log").write_text("changed")
    check("sha256sum")
    (work / "verify.py").write_text("raise SystemExit(1)")
    seal()
    check("non-zero exit")
    (work / "SHA256SUMS").write_text("")
    check("unreviewed manifest")
    (work / "READY").write_text("")
    check("READY")
    record["base"] = tip
    seal()
    check("unreviewed range")
    print("fast push checks passed")
