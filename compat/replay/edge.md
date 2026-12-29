# Replay with blocked queues and unfinished loads

With stock OTP 29.1.2 emu on PATH and a release direct CLI, run

```sh
python3 -B compat/replay/edge.py ./vm-cli
```

Use `--case blocked`, `--case pending_halt` or `--case binary_retry` to
isolate an entry. Each uses +S 4:4. Each stock outcome must match an
explicit expectation. The same BEAMs must give that outcome on threaded
and closed Bloom with JIT off. Both closed streams and status must repeat.
A command exceeding the 30-second watchdog fails its case.

* **blocked** uses seed 42 and a maximum grant of 1000000 to let scheduler
  one spawn two workers bound to four and immediately block normal
  scheduling. The root sleeps without receiving signals from them, unblocks,
  then resumes both. Each must answer from four before normal DOWN.
  Expect `result restored`. In closed replay the advances to 3 and 5 ms
  bracket visits on one by the parent and both workers. Both worker pids
  must reappear on four. A different live start order is immaterial.
* **pending_halt** leaves a host load undecided. The initializer waits,
  its caller on two waits, and the root has a future timer. A worker on
  four calls halt with status 285 and flushing disabled. Require status
  29, empty stdout and no closed advance. This does not exercise native
  port cleanup.
* **binary_retry** uses the same caller throughout. A malformed binary
  must fail with badfile, then an initializer exits by exception. Its
  caller must see on_load_failure with no callable export, switch from
  two to four and successfully load the same bytes. The root must call
  the export with no old code. Expect `result retried` without advances.

The last two use (seed, budget) pairs (0, 1) and (42, 37).
All cases retain the visit, reduction and digest checks in `multi.py`.
The runner reports excessive visit gaps even when the guest result is
correct and reproducible. A gap measures scheduler visits, including
empty visits. It does not by itself demonstrate starvation or an I9
violation. Serial observations cannot establish concurrency safety.
