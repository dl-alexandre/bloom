# Clock and scheduling probes

Use a JIT-off build and OTP 29 on PATH. Run the live checks first.

```sh
python3 compat/replay/run.py ./vm-cli --only live --records /tmp/peer-observations
python3 compat/replay/run.py ./vm-cli --only closed
```

Without `--only` these run in that order. The runner builds the probe modules
and a temporary OTP installation using the supplied executable. It does not
change the stock installation.

## Live handover

The loopback fixture closes a client after sending one fixed payload and
transfers the accepted socket directly or after polling its connected owner.
There is one busy actor per online scheduler. Each of Bloom and stock runs
300 attempts of **each** kind at 1, 2 and 8 online schedulers. The runner
checks every sequence number and the scheduler count reported by the VM.
The TSV rows record the transfer result and the first two mailbox observations
on the new owner, or the old owner if the transfer failed. A failed transfer
can happen on either system. The runner requires at least the proportion
in the existing regression (75%) and rejects any successful transfer that
did not deliver the payload followed by EOF. Check every count against the
baseline under the same load. These are live observations. They cannot
reconstruct kernel readiness from a scheduler seed.

The Blood test in `vm/clock_tests.blood` supplies the driver's EOF indication
at a known instant instead. It drives both paths through ownership transfer,
advances across the two-millisecond deadline and checks the old wake against
the new owner's wait. It does not require a socket.

See [peer handover under load](peer_load.md) for matched busy and idle
workers, replay receipts and a separate stock control.

## Closed runs

The runner repeats each probe and compares the entire schedule and result,
including intentional failures. It reports the first divergent line. It
requires two different winners in the contention case. It also checks
explicit steps, exhausted input, unchanged time between reads, date and
wall time, cancellation, name resolution, selective and suspended receives, large waits,
and refusal of multiple schedulers. An additional timer run exercises the
native host boundary with live inputs enabled.

The `timer_floor` probe checks both absolute timer APIs at the earliest
accepted deadline on OTP 29.1.2 and rejects earlier deadlines, including
values near the signed nanosecond limit. To compare with stock, compile
the probe as below and run
`erl -noshell -pa /tmp -eval 'ok = clock_probe:timer_floor(), halt().'`.

For a single case, use the same build and module search path on each run.
The direct probes for timers and the scripted step need no OTP modules.

```sh
erlc +strip_types -o /tmp compat/replay/clock_probe.erl
BLOOM_JIT=off BLOOM_REPLAY_SEED=42 BLOOM_REPLAY_TRACE=1 ./vm-cli --budget 37 -pa /tmp clock_probe timers
BLOOM_JIT=off BLOOM_ADVANCE_MS=0,2,5 ./vm-cli --budget 37 -pa /tmp clock_probe script
```
