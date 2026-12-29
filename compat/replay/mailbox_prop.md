# Seeded receive histories

Run these opt-in checks from the repository root. The first uses only Python 3.9+
and synthetic observations. The others use an existing vm-cli built with pinned
Blood, plus stock OTP 29.1.2 with the emu flavor on PATH. The runner calls
`erl -emu_flavor emu` and checks the running emulator and release. On Linux
the launcher looks for `beam.emu` in the ERTS bin directory. An emulator-only
installation may have just `beam.smp`. In an isolated copy of that installation,
`beam.emu` can point to the same verified interpreter. Check the flavor before
running the guest. A missing executable is a setup failure.

```sh
erl +S 1:1 -emu_flavor emu -noshell -eval 'emu = erlang:system_info(emu_flavor), halt().'
```

```sh
python3 -B compat/replay/mailbox_prop_test.py -v
python3 compat/replay/mailbox_prop.py ./vm-cli --seed 0 --count 16 --budget 37
python3 compat/replay/mailbox_prop.py ./vm-cli --seed 42 --budget 1
python3 compat/replay/mailbox_prop.py ./vm-cli --seed 18446744073709551615
```

Each unsigned seed chooses both a history and the closed scheduler stream.
The runner compiles the plan into mailbox_prop.erl in a temporary directory,
runs it on stock, then runs that same BEAM twice with one Bloom scheduler,
JIT off and full replay tracing. I13 requires identical exit status, output
and stderr including every turn and the final digest. The runner checks the
seed and counts virtual clock advances. It discards inherited replay settings.

## What counts as a legal result

Three workers live across batches. Each batch ends with a marker from each
worker. The receiver selects the markers, then reports its messages. The
Python model requires the previously saved prefix and exactly the new
messages (I6), in order within each sender (I7). Serial numbers distinguish
repeated payloads. Different senders may interleave differently on OTP and
Bloom. The model checks each merge independently before using it to predict
subsequent receives. It checks the entire final queue by consuming it with
ordinary receives. This covers one receiver and ordinary local messages.

A plan is a JSON list. Each operation gives one observation, followed by a
final drain. Sender IDs are 1 through 3. Sent tags are 1 through 4. Queries
may also use 5 to force a miss.

| Operation | Effect |
| --- | --- |
| `["batch",[1,2],[2,3]]` | Send tag 2 from worker 1 and tag 3 from worker 2. A batch takes 1 to 32 pairs. |
| `["tag",2]`, `["sender",1]`, `["any"]` | Take the first matching message with a zero timeout. |
| `["either",3,2]` | Try two clauses. An earlier tag 2 beats a later tag 3. |
| `["miss"]` | Wait for an absent message through a positive timeout. |
| `["wake",1,4]` | While blocked, receive a nonmatch from worker 1 with tag 4, then a matching reserved tag 0. The first stays queued. |

## Reproduction and reduction

```sh
python3 compat/replay/mailbox_prop.py ./vm-cli --seed 42 --budget 37 \
  --case '[["batch",[1,1],[1,2],[1,3]],["either",3,2],["miss"],["wake",2,4],["any"]]'
```

On failure retain stderr. It includes the seed, budget and a shell command
with the literal history so generation can be bypassed. Keep the same
executables, OTP installation and probe sources. On a repeated Bloom failure
the runner tries removing chunks, individual operations and individual sends.
It recompiles every candidate and requires stock to pass and the same Bloom
failure category to recur. The printed reduced plan admits no single deletion
under that test. This is a local minimum by deletion. The category can cover
more than one underlying bug, so keep the original command too.

A nonrepeating failure, timeout, compilation error or stock disagreement
fails the run without claiming a reduction. No shared gate invokes this test.
