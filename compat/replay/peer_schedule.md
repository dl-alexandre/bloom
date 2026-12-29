# Modeled peer schedules

Run these opt-in checks with the pinned Blood compiler, a JIT-off VM and
OTP 29.1.2 on PATH. Use a fresh directory for the records.

```sh
export BLOOM_JIT=off
scripts/blood test vm
python3 -B compat/replay/peer_schedule_tests.py
records=$(mktemp -d)
python3 compat/replay/peer_schedule.py ./vm-cli --records "$records"
python3 compat/replay/peer_schedule.py ./vm-cli --reproduce "$records/poll-42.json"
python3 compat/replay/peer_schedule.py ./vm-cli --reproduce "$records/strict-0.json"
```

The last command should print `matched modeled strict seed=0 status=1
peer_already_closed` and exit **1**. A comparison or input error exits 2.
The campaign checks each run twice and requires both outcomes of the
unfiltered callback race. Each JSON file includes the function, seed,
clock script, budget, exit status, output and trace. Keep the same VM,
OTP installation, compiler and probe sources for reproduction. On a
divergence the campaign preserves both observations and reports the first
different trace line or a changed result. The Python unit tests use
synthetic records and a stubbed subprocess.

## Inputs and observations

The Blood test uses three actors and the VM's own manual clock, timer
queue, port requests, owner changes and end-of-turn acknowledgements.
The low three seed bits enumerate a connected query, expiry before go,
and a one-millisecond shift. The test injects a small active payload and
`BEFORE_EOF`, lets the old owner skip that payload, then advances by
0, 1, 2 or 3 ms. The driver has a two-millisecond wait. An early transfer
must keep the old deadline from releasing the new owner's query. After
expiry the port ends and the old owner observes the payload and close
before a rejected transfer reply. The test compares complete actor traces,
including clock changes, and checks the inboxes and outstanding timers.
It supplies the stream flag, driver replies, close indication and library
forwarding policy. It omits native callbacks, port links and socket I/O.

The BEAM probe separately runs through the closed CLI scheduler. Its seed
selects reduction budgets. It uses ordinary messages to model a peer and
sets two absolute alarms on a clock starting at 1 ms.

| Clock steps | go at 2 ms | EOF at 3 ms | Required observation |
| --- | --- | --- | --- |
| 1,1 | delivered first | delivered after the transfer | new owner gets data then close |
| 2 | delivered at 3 ms | queued before any new request | old owner gets data then close |

Direct and polled runs check both rows. The strict negative control treats
the second row as a failure. The callback probe uses two monitored senders
with distinct references. A selective receive must find the right close in
either order and leave exactly one older close. The unfiltered control
fails with `stale_close` when the older close arrives first. Reproduce
that case using the path printed with that outcome.

These inputs cannot reveal kernel readiness, explain a stock outcome or
measure a live transfer rate. The [live comparison](README.md) remains
independent, with its original attempts, thresholds and failure conditions.
