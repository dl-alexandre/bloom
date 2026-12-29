# Closed crew parity and progress

This is an opt-in companion to `multi.py`. Put stock OTP 29.1.2 emu on
PATH and supply a release build of the direct Bloom CLI.

```sh
python3 -B compat/replay/parity.py ./vm-cli
```

The runner checks the stock emulator flavor and release, compiles the probes
once with that installation's compiler, and runs the same BEAM files on stock,
ordinary threaded Bloom with the JIT off, and closed crew replay. The temporary
directory contains both module versions. Only the first is on the search path.
The second is a binary literal in the probe so the guest needs no file access.

For each case stock must agree with the explicit outcome. Both Bloom modes
must agree with stock on the result or exit reason and status. The stock
wrapper maps an explicit guest exit to status 1. A VM halt bypasses that
wrapper. Bloom runs with budget 1 and 37, using seeds 0 and 42 respectively
in replay. Each closed run repeats with identical inputs. Both streams and
the status must reproduce. The runner also uses the visit and digest check
from `multi.py` and checks the header, clock advances, grants and summary.

| Entry | +S | What must happen |
| --- | --- | --- |
| publish | 2:2, 4:2 | A blocked initializer holds a direct caller and two load requests. A refused update leaves the first version callable. A successful one changes the exported function and leaves old code. Another scheduler observes each version and the matching persistent term. |
| retry | 4:2 | A missing file and a refused first initialization leave no callable export. A different queue retries successfully. The root exits with the recovery marker and counts, status 1. |
| drain | 4:1, 4:2 | Bring every queue online, set a timer on the last, release the binding, shrink to one and resume. The worker sends two ordered messages before its monitored exit. Restore the initial count. |
| shutdown | 4:2 | A bound worker halts the VM after a timeout. The waiting root must produce no result and the status must be 23. |

Only closed runs require exact deadlines. In live execution a timer may
already have fired before the count changes. The closed clock makes this
order testable because the parent stays runnable until it has reduced the
count and sent the resume message. Each child command has a 30-second
watchdog. A timeout fails the run and identifies the case. It does not
establish an I9 violation or a wall-time bound. Serial replay alone cannot
establish thread safety.
