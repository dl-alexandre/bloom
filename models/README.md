# Models

Four finite models of the runtime's design, the real runtime driven through them, and long random runs of
the real runtime against a slow and simple oracle. Nothing depends on this package.

```
scripts/blood test models                              # everything below except the OTP script
scripts/blood test models --engine native --release    # the same, optimised
escript models/otp_intensity.escript                   # needs OTP 28 or 29; prints the numbers a test expects
```

30 tests. With the 26 of `runtime/` they took 17 s on 8 cores with `BLOOD_NO_VERDICT_CACHE=1`. The longest
takes about 13 s of the runner's 30 s limit per test. On a slow or busy machine raise the limit with
`BLOOD_TEST_TIMEOUT_MS`.

Every state count below is in a test. A model that quietly loses behaviour fails.

## Three kinds of evidence

- **Proven in the model.** `verify` visited every state the model can reach, and the property held in each.
  This is about the design, at the size given.
- **Compared.** Every step of a model was also made by the real runtime, from a fresh start each time. It had to
  give the same answers and reach the same state. "Every step" means all steps of the coarse model, where a
  whole turn is one step, because a turn cannot be watched from outside.
- **Tested.** Random runs. They show that no difference was found, nothing more.

## Models

| Model | Size | States | Steps | Compared with the runtime |
|---|---|---|---|---|
| `mailbox`: who owns a payload. 2 senders with 2 payloads each, 1 receiver that can end at any point | room for 1 | 3,053 | 17,820 | all |
| | room for 2 | 3,413 | 18,824 | all |
| | room for 4 | 2,805 | 14,728 | all |
| | room for 3, 2 in the whole runtime | 3,413 | 18,824 | all |
| `sched`: life cycle, run queue, slots. 3 alive at once, 2 lives per slot, budget 2, 1 message each | 4 lives | 8,474 | 57,652 | coarse: 1,084 states, 289,846 steps |
| | 5 lives | 31,082 | 235,984 | no |
| | 5 lives, 2 messages each | 81,110 | 608,539 | no |
| | 5 lives, budget 3 | 46,318 | 370,270 | no |
| | 5 lives, 1 life per slot | 9,471 | 69,953 | no |
| `edges`: monitors, ownership, exits that cause exits. The host counts as a life | 3 lives, 3 edges | 310,023 | 1,602,751 | no |
| | the same, endings mixed | 558,247 | 5,422,303 | cannot be |
| | chain of owners: 4 lives, 3 edges | 63,146 | 270,273 | coarse, 2 edges active at once: 23,611 states, 478,418 steps |
| | the same, endings mixed | 227,604 | 1,859,381 | cannot be |
| | 4 lives, 1 of them born later, 2 edges | 32,505 | 149,071 | coarse: 14,403 states, 461,599 steps |
| | the same, endings mixed | 94,725 | 842,235 | cannot be |
| `intensity`: `max` 0 to 3 with `window` 0 to 4, clock 0 to 9, 20 cases together | | 2,027,482 | 2,027,462 | clock 0 to 6: 42,096 states, 42,076 steps |

"Endings mixed" lets live actors act between any two steps of reclaiming a dead one. The runtime never does
that. The invariants hold there too, so they do not depend on it.

`sched` was also compared with 3 lives: 2 at once (90 states, 12,660 steps), 3 at once (232, 38,082), one
life per slot (61, 8,687) and 2 messages each (148, 23,463).

`verify`'s liveness checker proved two things "in the end": in `sched`, that every runnable actor and every
actor with mail gets a turn (4 lives and 5 lives), and in `edges`, that what began to end is gone (4 lives, 2
edges, endings mixed). Both assume only that the runtime goes on taking its own steps.

## Invariants

| | Proven in the model | Compared or tested on the runtime |
|---|---|---|
| I1 no actor runs twice at once, or is queued twice | `sched` | compared, random |
| I2 the dead never run | `sched`, `edges` | compared, random |
| I3 a stale address reaches nobody | `sched`, with slots reused and retired | compared, random (dead and made-up addresses) |
| I4 one owner per payload | `mailbox` | compared, random with `linear` payloads that are counted |
| I5 a refused payload returns | `mailbox` | compared, random (all three refusals) |
| I6 no message doubled | `mailbox` | compared, random |
| I7 order per sender | `mailbox` | compared, random (the whole order of events) |
| I8 a suspended actor uses no budget | `sched`: it is never in the queue | compared, random (reductions of every turn) |
| I9 nobody waits for ever or overruns | `sched`: at most the turns ahead of it when it joined; never beyond the budget | compared, random |
| I10 an ending reclaims everything | `mailbox`, `sched`, `edges` | compared, random, and after `shutdown` |
| I11 a monitor fires once | `edges`: mutual monitors, dead targets, cancelling against ending | compared, random |
| I12 restart intensity | `intensity` | compared, and against OTP's own code |
| I13 same inputs, same trace | not modelled | random only |

A budget is a promise about `Context.spend`. `Context.charge` may exceed it by design and says so in the
counters. The models leave `charge` out, the random runs use it. The same goes for `pass_turn` and `prefer`.

## Restart intensity and OTP

The model runs a transcription of `add_restart` and `can_restart` beside the runtime's rule: they decide the same
in every state, also when OTP's shortcut for few restarts is set to 1 or 2 instead of 1000 (4,054,964 states).
A transcription can be wrong, so `otp_intensity.escript` cuts the functions out of the installed
`supervisor.erl` and runs them over all 12,672 cases of five failures at times 0 to 7, `max` 0 to 3 and `window` 1
to 4. The real supervisor gives up at the same failure in each:

```
OTP 28: 12672 sequences, gave up in 11024, digest 339212866
```

A restart exactly `window` ago counts in both. Differences that remain:

- OTP refuses a period of 0. `Intensity.window` accepts it: only restarts at the same moment count.
- OTP treats `shutdown` as a normal end for a transient child. Here only `Exit.Normal` is.
- OTP retries a child that fails to start during a restart, and counts that. Here the supervisor fails.

## Random runs

The following counts and seed rule were recorded with Blood 0.0.22.
For the current `verify` inputs and the comparison on identical tapes, see
[the upgrade notes](../docs/blood_upgrade_0_0_26.md).

Three campaigns of 4,000 cases with 80 host operations each: 960,000 operations, 186,880 turns, 66,436 endings and
1,200,727 trace entries, each compared with the oracle. Seeds 1,000,000, 2,000,000 and 3,000,000. `verify` runs
case `i` on seed + `i`, so seeds closer together than 4,000 would repeat the same cases.

Operations are spawn, send, post, monitor, demonitor, kill, receive, clock and run. Messages carry up to
four orders of the same kinds for the actor that gets them, and may tell it to stop, fail or keep working.
Limits are small and drawn per case: budget 1 to 5, mailbox 1 to 3, actors 2 to 5, messages 2 to 6, monitors
1 to 5, and 1, 2, 3 or the default 4,294,967,295 lives per slot. A test insists that every limit and rare path came up at least
100 times per campaign.

After every operation these must agree with the oracle: the new trace entries, all counters, `is_alive` for
every address ever given, what each actor holds and saw, and how often each payload was disposed of. `audit()`
must be empty, and messages must balance:

```
sent = delivered + reclaimed + queued
```

Each case runs on three runtimes. The second gets the same calls and must write the same trace. The third
gets one long `run` where the others get up to four short ones, and must write the same trace too. After
`shutdown` every payload made was disposed of exactly once in all three.

A failure prints the shortest case found and a token to replay it.

## Can these checks fail?

- Each model has broken designs the checker must refuse, with the reason it must give: 8 for `mailbox`, 10
  for `sched` (2 of them also by the liveness checker), 7 for `edges`, 4 rules for `intensity`. One of those
  rules is the runtime's own earlier one, which forgot restarts at the edge of the window once the clock had
  passed it.
- Comparing the runtime with a wrong model fails too: 4, 7, 6 and 4 of them.
- The random runs fail for 11 wrong oracles, and for two runtimes given different inputs.

## What is assumed, and what this does not show

- That the Blood compiler, its standard library and `verify` are correct.
- One thread. No trap: a trap ends the whole program and nothing here models it.
- Nothing beyond the sizes in the table. A fault that needs six actors, five edges, a third generation or a
  mailbox of five is outside the models. That small sizes find most faults is experience, not proof.
- `Raised`, `Exited` and `Fault` do not differ from a normal end in the models, and the random runs reach only
  `Raised`. Reasons and codes are compared only there.
- The state of a comparison is what the public interface, the trace and `audit()` show. A fault they all hide
  stays hidden. `audit()` runs once for each distinct sequence of calls, which relies on I13.
- The supervisor's list of recent restarts is private. Its decisions are compared, not the list.
- Memory use, speed and the engines in `guest/` and `beam/` are not touched.

## Files

- `*_model_tests.blood`: the models. `*_real_tests.blood` and `*_tests.blood`: the runtime driven through them,
  and the tests. `verify` is a dependency of tests only, hence the names.
- `stage.blood`, `house.blood`: an engine that carries out a written plan, and the runtime around it.
- `ward.blood`: a supervisor with two children.
- `crew.blood`, `oracle.blood`: the actors of the random runs, and what the runtime should do with them.
- `seq.blood`, `report_tests.blood`: a list in one word, and the reading of verdicts.
