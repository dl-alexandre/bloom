"""I7, I9. Run with VM set to the standalone executable."""
from pathlib import Path
import os
import re
import subprocess
import tempfile

vm = Path(os.environ["VM"]).resolve()
source = Path(__file__).resolve().with_suffix(".erl")
with tempfile.TemporaryDirectory() as work:
    subprocess.run(["erlc", "-o", work, source], check=True, timeout=30)
    env = dict(os.environ, BLOOM_JIT="eager", BLOOM_JIT_STATS="stderr")
    for flags, count in [(["+S1"], 1), (["+S", "8:4"], 8)]:
        result = subprocess.run([vm, *flags, "--stats", "-pa", work, "cli"],
                                env=env, capture_output=True, timeout=20, text=True)
        print(flags, result.returncode, result.stdout, result.stderr)
        assert result.returncode == 0 and result.stdout.strip() == f"result {count}"
        assert "1 timers of which 1 with a message" in result.stderr
        if "jit:" in result.stderr:
            assert re.search(r"entered [1-9][0-9]* times", result.stderr)

    # I8, I10. A live process cannot retain a queue of obsolete receive alarms.
    result = subprocess.run([vm, "+S1", "--stats", "-pa", work, "cli", "alarms"],
                            env=env, check=True, capture_output=True, timeout=20, text=True)
    print("alarms", result.stdout, result.stderr)
    assert result.stdout.strip() == "result true"
    due, messages = map(int, re.search(r"(\d+) timers of which (\d+) with a message", result.stderr).groups())
    assert messages == 1 and due < 64

    # The path exists, but reading it as a module must fail.
    Path(work, "unreadable.beam").mkdir()
    result = subprocess.run([vm, "--schedulers", "8", "-pa", work, "unreadable"],
                            capture_output=True, timeout=20, text=True)
    print("read error", result.returncode, result.stderr)
    assert result.returncode == 2 and "unreadable.beam" in result.stderr

    for flags, total, specified in [(["+S8:4"], 8, 4), (["+S", "8:8"], 8, 8),
                                    (["--schedulers", "8"], 8, 0), ([], 8, 0)]:
        result = subprocess.run([vm, *flags, "-pa", work, "cli", "counts"],
                                env=dict(env, BLOOM_SCHEDULERS="8"), check=True,
                                capture_output=True, timeout=20, text=True)
        print(flags, result.stdout)
        values = result.stdout.strip().removeprefix("result {").removesuffix("}").split(",")
        quota = total if values[4] == "unknown" else int(values[4])
        online = specified or min(total, quota)
        assert list(map(int, values[:4])) == [total, online, total, min(online, quota)]
