# Closed timer properties

Run from the repository root with Python 3.10 or newer, OTP 29.1.2
`erlc` on PATH and a JIT-off build of the CLI. The first two commands use
only synthetic inputs. The others compile temporary
Erlang modules and run them through the CLI with one scheduler.

```sh
python3 -B compat/replay/timer_prop_test.py
python3 -B compat/replay/timer_shrink_test.py
python3 compat/replay/timer_prop.py ./vm-cli --seed 0 --count 32
python3 compat/replay/timer_prop.py ./vm-cli --seed 18446744073709551615
```

Each unsigned seed determines both the history and the replay turn budgets.
Even seeds use the next deadline. Odd seeds alternate zero and one millisecond
steps, checking the next deadline at every step. Seeds congruent to 15 modulo
16 also build up a queue of 68 timers interleaved with silent cancellations
before the next wait.

The guest receives only operations. It reports the monotonic millisecond
and answer after each one. It checks reference uniqueness, the reference
in each timeout and asynchronous reply, and final mailbox emptiness. The
Python model keeps live timers in insertion order and scans them for the
next deadline. Relative delays skip the partial first tick. Absolute
timers use a positive offset added to the current reading. A timed receive
has its own local deadline, which disappears on a match. Each history ends
with a wait beyond the longest delay, a read of every reference and enough
nonblocking receives to inspect all remaining messages.

The runner checks for duplicate or lost messages (I6), delivery order
(I7) and identical status, output and complete replay traces (I13).
It also checks the v1 budgets, digest, summary, every advance and every
expiry. A cancelled timer or replaced wait that only wakes the scheduler
can therefore fail the test even when the guest result is correct. Ties
exercise the closed host's insertion order and delivery before resumption.
These are single-node manual clock properties. They make no assertion
about ordering on a live OTP clock.

## Reproducing a failure

Use the same sources, Python version, compiler and CLI. The runner prints
the seed before each trial. On a repeatable mismatch it tries deleting
chunks, groups of cancellations and individual operations. Removing a timer
drops its dependent operations. It also tries shortening equal offsets
together, accounting for the extra tick on relative timers, then each
delay separately. Every change regenerates the terminal checks and clock
script. The search restarts after each accepted change. For a deterministic
failure, no single deletion or smaller individual delay reproduces the
same failure at the end. This does not guarantee the shortest history.

A candidate must reproduce the original kind and mismatch. For a wrong
answer this includes the original operation number (or terminal check),
operation with arguments, expected observation and actual observation.
Unrecognized answers retain the remaining output. Trace comparisons
retain the line number, which can prevent removing earlier work. Repeating
the same input must reproduce both complete runs byte for byte. The runner
reconstructs and rechecks the final history from its replay arguments.

The printed operation numbers refer to the original seed. These commands
run a full history, a subset containing the tied deliveries and their
receive, and the same subset with shorter delays that still tie.

```sh
python3 compat/replay/timer_prop.py ./vm-cli --seed 42
python3 compat/replay/timer_prop.py ./vm-cli --seed 42 --keep 2,4,10,12
python3 compat/replay/timer_prop.py ./vm-cli --seed 42 --keep 2,4,10,12 --delays 2=1,4=2,10=1
```

Use the reported `--keep` and optional `--delays` verbatim. Use `--keep -`
for the terminal checks alone. Both lists require increasing original
indices. Each delay must shorten a retained arm, wait, take or sleep.
Absolute offsets must stay positive. Invalid or dangling indices fail.
A nonrepeating mismatch, compiler error, launch error or subprocess timeout
also fails the command and is never counted as a successful reduction.

## Check that shrinking preserves the failing observation

Run `python3 -B compat/replay/timer_identity.py` for an offline check.
It starts with a nine-operation slice of seed 42 and enumerates every
deletion mask. An independent table records which operations depend on
each timer. The check injects an incorrect answer at a final read or
an empty drain slot. A smaller history must identify the same timer or
drain slot even if a different one would have returned the same answer.
It checks the arguments needed to replay each reduced history. The
delays in this slice are already at their minimum values.

Run `python3 -B compat/replay/timer_ties.py` to check changing delays.
For seeds 16 and 17 it injects a reversal of the first two deliveries
with the same deadline. A separate calculation identifies the drain
slot, clock and both timers. The reducer must retain all four, even
when it shortens a relative and an absolute delay together. The check
reconstructs the history from the printed replay options and tries
each neighboring deletion or delay reduction. Both offline checks
use synthetic failures and run without a VM.
