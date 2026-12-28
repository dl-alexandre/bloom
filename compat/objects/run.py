#!/usr/bin/env python3
"""On Linux, run with OTP on PATH and VM set to the Bloom executable."""
import os
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
vm = Path(os.environ["VM"]).resolve()
info = 'io:format("~s ~s ~s", [code:root_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().'
root, release, version = subprocess.check_output(["erl", "-noshell", "-eval", info], text=True).split()
paths = [arg for name in ("erts", "stdlib") for arg in ("-pa", next(Path(root).glob(f"lib/{name}-*/ebin")))]
expected = [f"worker {place} answered" for place in ("control", "open", "close")] + ["ok"]
with tempfile.TemporaryDirectory() as work:
    subprocess.run(["erlc", "+deterministic", here / "objects.erl", here / "probe_load.erl"], cwd=work, check=True)
    for name in ("objects", "good", "bad"):
        link = ["./objects.so"] if name == "bad" else []
        subprocess.run(["cc", "-pthread", "-shared", "-fPIC", f"-I{root}/usr/include", here / f"{name}.c",
                        *link, "-o", f"{name}.so"], cwd=work, check=True)
    for n in (2, 8, 16):
        stock = ["erl", "+S", str(n), "-noshell", "-eval", "erlang:display(objects:start()),halt()."]
        bloom = [vm, "--schedulers", str(n), "--otp", release, version, "-pa", ".", *paths, "objects", "start"]
        for cmd in (stock, bloom):
            result = subprocess.run(cmd, cwd=work, text=True, stdout=subprocess.PIPE, timeout=20)
            lines = result.stdout.splitlines()
            if cmd is bloom and lines:
                lines[-1] = lines[-1].removeprefix("result ")
            print(release, n, "stock" if cmd is stock else "Bloom", result.returncode, lines)
            if result.returncode or lines != expected:
                raise SystemExit(1)
