# Peer handover with and without load

These opt-in probes leave the replay suite and its verdicts unchanged.
Use the same OTP 29.1.2 emu installation on PATH throughout. The runner
checks its release stamp and emulator flavor. Use the pinned Blood 0.0.28
build with JIT off for closed replay. The Python tests use synthetic
records and stub calls.

```sh
python3 -B compat/replay/peer_load_tests.py
```

## Closed model

```sh
closed=$(mktemp -d)
python3 -B compat/replay/peer_load.py ./vm-cli --records "$closed"
python3 -B compat/replay/peer_load.py ./vm-cli --reproduce "$closed/poll-busy-42.json"
python3 -B compat/replay/peer_load.py ./vm-cli --reproduce "$closed/strict-idle-0.json"
```

The last command should report a match and exit 1 for the intentional
error. A check or input error exits 2. Keep the executable, module sources,
compiler and OTP paths fixed. Run the matrix in a fresh directory. The
runner saves each first observation with its inputs and compares the
entire trace, status and output on a second run. It saves both observations
on a mismatch and reports the first differing trace line when applicable.

The runner reserves `peer-load.sha256` in an empty directory before
the first observation. An interrupted run can leave all 20 JSON files
and an empty receipt. Only a completed run writes the digest after all
repeats and busy versus idle checks pass. The digest covers the records
in case, seed and arm order, each serialized with Python's
`json.dumps(record, sort_keys=True)` and a newline. It does not
authenticate the recorder. A single replay checks one observation.
Keep its original case, arm and seed in the filename.

The seed (0 or 42) chooses turn budgets up to 37 on one FIFO scheduler.
Both arms explicitly use closed inputs. A common seed supplies the same
stream of limits. Different actors can consume those limits on different
turns. Compare traces within an arm. Across arms compare the required
outcome and check that the intervention was visible.

The old owner skips the data until go. It starts one monitored worker,
waits for ready, optionally queries the modeled owner, then requests
transfer. It sends stop after the reply and checks for a normal DOWN.
The idle worker waits for stop immediately. The busy worker first does
150 zero-timeout polls even if stop is queued. No work depends on a
future clock tick. The clock advances only after runnable work drains.

| Clock steps from 1 ms | Required order | Both direct and poll |
| --- | --- | --- |
| 1,1 | go at 2 ms, transfer and forwarding before EOF at 3 ms | new owner observes data then close |
| 2 | go and EOF posted at 3 ms before another turn | old owner observes data then close on refusal |

The strict control asserts success on the second row and must fail with
`peer_already_closed` in both arms. A different reason, unexpected
success, changed delivery, extra input, missing worker or divergence fails
the check. The two alarm targets identify the old owner and parent.
Between go and the next clock step (or completion on the single step)
the fixture has exactly one other actor, the worker. Both arms require
an old-owner turn between worker turns. The busy arm must show more
worker turns for each matched case and seed. Failure of that check
invalidates the load contrast even if the mailbox results agree.

The model supplies data, ownership policy, forwarding and EOF as ordinary
messages. The clock script fixes which transfer window is tested.
No seed describes kernel readiness, native callbacks or a live rate.

## Loaded results

On 2026-12-29 each historical comparison ran a separate stock control.
Each entry below gives successful stock transfers in direct mode and
polling mode, with 300 attempts per mode. Each campaign compared a candidate
revision and its parent in separate runs.

| Campaign | Bloom revision compared | 1 scheduler | 2 schedulers | 8 schedulers |
|---|---|---:|---:|---:|
| First | Candidate | 0 / 112 | 0 / 0 | 26 / 12 |
| First | Parent | 0 / 123 | 0 / 0 | 2 / 17 |
| Second | Candidate | 1 / 125 | 0 / 0 | 0 / 0 |
| Second | Parent | 1 / 95 | 0 / 0 | 14 / 13 |

Bloom transferred ownership in all 300 attempts in every cell. Stock
fell below 225 in every cell, so all four comparisons failed. On each
successful transfer the new owner received data followed by close.
On every failed transfer the old owner received the same sequence.
The records omit the transfer error reason. The effect of load remains
open until the matched controls below run.

## Separate stock loopback control

Keep the existing loaded stock, Bloom and parent rows unchanged. The
reported discrepancy was confined to stock under the observed conditions.
Its cause remains open. Check the original stock installation, host
conditions and scheduler counts against the saved run before comparing.
A missing or unmatched baseline leaves the comparison inconclusive.

For each **missing** stock control only, choose N from 1, 2 and 8 and
use the same new records directory. Each invocation needs separate
admission. Do not repeat a completed cell after a failing verdict.

```sh
python3 -B compat/replay/peer_load_live.py --records "$controls" --collect "$N"
```

This compiles a temporary copy of `closed_peer.erl` with only the worker
list range changed from `lists:seq(1, N)` to `lists:seq(1, 0)`. It runs
stock with `+S N:N` and no replay inputs. It preserves direct then poll,
300 attempts each, the 3000 ms transfer timeout, 100000 input retries,
the 180 s subprocess timeout and the original public TSV columns. It
refuses to overwrite a control. No Bloom installation is built.

Once all controls exist, compare the original `stock-N.tsv` files to
`stock-unloaded-N.tsv` offline. The following command starts no VM.

```sh
python3 -B compat/replay/peer_load_live.py --loaded "$loaded" --records "$controls"
```

Each mode and scheduler count independently requires 225 or more ordered
successes out of 300 and zero other successful transfers. Every failed
transfer retains both observations. A failing cell returns 1 even if
the other condition passes. Missing, repeated or malformed rows and
launch errors return 2. Report each cell, including any failure, without
pooling. A failure without load contradicts a claim that these workers
are necessary for that failure under those conditions. A pass without
load leaves timing, the historical run order and other host differences
uncontrolled. Neither outcome identifies a cause or clears the prior gate.
