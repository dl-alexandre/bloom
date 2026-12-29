# Closed replay with several scheduler queues

Use the direct module runner with an explicit count of at least two.
The following probe needs the same build, module files and search path on
each run. Use OTP 29.1.2 for the probe compiler and the pinned Blood build.

```sh
work=$(mktemp -d)
erlc +strip_types -o "$work" compat/replay/multi_probe.erl
BLOOM_JIT=off BLOOM_REPLAY_MULTI=1 BLOOM_REPLAY_SEED=42 BLOOM_REPLAY_TRACE=1 \
  ./vm-cli --schedulers 2 --budget 1 -pa "$work" multi_probe race
python3 compat/replay/multi.py ./vm-cli
python3 compat/replay/run.py ./vm-cli --only closed
```

`BLOOM_REPLAY_MULTI=1` selects this mode. The seed defaults to zero.
`--schedulers N` makes all N ordinary queues online at startup.
`+S N:M` sets the online count to M. An omitted total, a single
scheduler, OTP boot and `BLOOM_REPLAY_EXTERNAL=live` are refused.
With the switch absent or zero the original [one-scheduler
replay](../compat/replay/README.md) and normal threaded modes apply.

## What a seed controls

One host thread drives the shared places, queues and worker runtimes
created by the ordinary crew setup. No scheduler threads start. Each
round draws every ordinary scheduler once without replacement. Each
visit calls `Runtime.step_by` once, including its priority, binding,
handoff and stealing rules. Empty visits consume no reduction budget.
A second stream chooses the budget for each execution, subject to the
remainder of a passed turn. The closed interpreter runs inside the
crew's publication protocol so a module change is visible at the next
turn.

The trace uses one-based scheduler and visit numbers. A gap between
visits records scheduler attempts with no turn. The digest covers
visit, scheduler, raw process address, granted budget, virtual time
and accumulated reductions. Compare the entire trace, output and
exit status. A matching digest alone does not compare outcomes.

Every scheduler gets one opportunity per round, at most `2*N-1`
visits from one opportunity to its next. Actor progress still depends
on the queue's priority rules ([I9](invariants.md)). The bound is on
visits, with no wall-time guarantee. This explores serial interleavings.
It cannot reconstruct simultaneous execution, lock races or live input.

## Clock and input boundary

Each worker inherits the same manual clock and starts without a random
key. The host handles loads and initializers between turns. It expires
all scheduler timer heaps in scheduler number order, then the host heap.
Time advances only with all ordinary queues empty, to the earliest
remaining deadline or by the next `BLOOM_ADVANCE_MS` step. A rejected
step or exhausted script ends the run with status 2. Time stays fixed
while a process is continuously runnable.

The same closed request list as in one-scheduler replay permits module
inputs and codec work. Other host requests, native work and dirty
workers are refused. Keep the executable, resource limits, arguments,
module files and search path fixed. The probes check binding at spawn,
moving a worker to another queue with `process_flag(scheduler, 2)`,
and releasing that binding.

## Evidence to run

[The runner](../compat/replay/multi.py) repeats successful and failing
runs byte for byte, recomputes scheduler selection and the digest, and
requires both winners with all grants capped at one reduction. It checks
four simultaneously ready bound workers, deadlines on separate heaps,
script exhaustion, an exception, a stuck receive, a refused directory
listing and configuration errors. The [Blood tests](../vm/cli/replay_multi_tests.blood)
check rounds through 1024 schedulers and the original budget stream.
