# Replay a deliberately wrong cancellation

With the timer property files in this directory, Python 3.10+, OTP 29.1.2
`erlc` on PATH and the JIT-off CLI, run this opt-in test from the root.

```sh
python3 -B compat/replay/timer_integration.py ./vm-cli
```

The test runs seed 1 with the original guest. In a temporary directory it
copies the Python runner and reducer unchanged and writes a guest that
still calls `cancel_timer/1` but reports `0` for `false`. Operation 6 has
already cancelled the timer armed by operation 3. The second cancellation
at operation 8 must now give the wrong answer at millisecond 1.

The test requires the runner to print `--seed 1 --keep 3,6,8 --delays 3=1`.
It passes the printed arguments to two fresh runner processes. The original
guest must pass again. The faulty guest must reproduce the same wrong
observation and the same reduced diagnostic, history and replay arguments.
The runner checks both executions and the closed clock trace on each trial
(I6, I7, I13). No fault is installed in the CLI or the checkout.
