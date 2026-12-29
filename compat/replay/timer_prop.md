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
