#!/usr/bin/env python3
"""Compare native records on OTP 29 and Bloom. Set VM to the built executable."""
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
VM = Path(os.environ["VM"]).resolve()
ENV = dict(os.environ, ERL_CRASH_DUMP="/dev/null")


def compare(work):
    stock = Path(subprocess.check_output(
        ["erl", "-noshell", "-eval", "io:put_chars(code:root_dir()),halt()."],
        env=ENV, text=True))
    bloom = work / "bloom"
    subprocess.run([ROOT / "scripts/otp.sh", stock, VM, bloom], check=True)
    for version, flags in [("old", []), ("new", ["-DNEW"])]:
        subprocess.run(["erlc", *flags, HERE / "record_version.erl"], cwd=work, env=ENV, check=True)
        (work / "record_version.beam").rename(work / f"{version}.beam")
    subprocess.run(["erlc", "-W0", HERE / "record_versions.erl", HERE / "record_edges.erl", HERE / "record_probe.erl"],
                   cwd=work, env=ENV, check=True)
    program = ('io:format("~0p~n",[{record_probe:run(),record_versions:run(),record_edges:run()}]),'
               'record_probe:sample("answers",100000),halt().')
    for mode in ["stock", "off", "on", "check"]:
        erl = (stock if mode == "stock" else bloom) / "bin/erl"
        result = subprocess.check_output([erl, "+S", "1:1", "-noshell", "-eval", program],
                                         cwd=work, env=dict(ENV, BLOOM_JIT=mode))
        data = work / "answers"
        if mode == "stock":
            expected = result
            data.rename(work / "reference")
        else:
            if result != expected:
                raise SystemExit(f"{mode} fixture differs\n{expected!r}\n{result!r}")
            subprocess.run(["cmp", work / "reference", data], check=True)
            print(mode, "fixtures and 100000 terms agree")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        compare(Path(directory))
