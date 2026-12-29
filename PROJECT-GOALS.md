# Project goals

Policy updated 2026-12-29. Keep results attached to the revision measured. The [fast gate](DESIGN-PRINCIPLES.md#before-every-push) controls pushes to main. M5 completion and release require zero likely dealbreakers at both scheduler counts and matching answers throughout the full table.

For a deciding run leave `BLOOM_JIT` unset or set it to `off`. An external harness must run
`scripts/gate.py || exit 1` first and keep its output with the table. Set `BLOOM_EXPERIMENT=trial`
to label a separate experiment. Mixed-mode comparisons always print an experiment label.

## Workloads and growth

Nightly runs compare retired user instructions in Bloom and stock OTP 29.1.2 with both JITs off. Repeat the [48 fixed cases](bench/vm/nightly-48.tsv) at one and four schedulers. Report increases among the original 18 and 19 flagged rows separately from new increases and inconclusive comparisons. The [investigation groups](docs/nightly-performance.md) cover all 37 flagged rows. Map lookup and ordering account for 12 of those rows.

The five changes in `caf11754..82a0e540` cover atom lookups in flat maps,
map node copying, register swaps, monitor cancellation and boxed equality. The sample
protocol identifies all 96 case and scheduler combinations. Attributing a result to a
specific path still requires evidence that the case exercised it.

On `82a0e540`, variable polling left 32 of the 37 flagged positions
inconclusive in the first sample. A fresh run synchronized the two ends
of each measured interval with blocking reads. Each VM and scheduler
combination passed calibration. Both rounds agreed on the direction of
all 96 comparisons. All 48 control and 4,608 workload answers matched.

| Positions where Bloom retired more instructions | 1 scheduler | 4 schedulers |
| --- | ---: | ---: |
| Map lookup and ordering | 6 of 6 | 6 of 6 |
| Map construction | 4 of 4 | 4 of 4 |
| Equality | 3 of 3 | 3 of 3 |
| Dispatch | 3 of 3 | 3 of 3 |
| Client processing | 2 of 2 | 3 of 3 |
| **Previously flagged** | **18 of 18** | **19 of 19** |
| Other sampled positions | 29 of 30 | 28 of 29 |

Bloom retired fewer instructions in the other two positions, one at
each scheduler count. The counts include synchronization and VM work
inside the interval. Only a complete timing table can change the
milestone results below.

| Goal | Measure | Record on 2026-12-28 | State |
| --- | --- | --- | --- |
| 480 cases, 1 scheduler, 0 likely dealbreakers | External table, `scripts/gate.py` | `1d2d988edc6e` off, 18 of 480 | Open |
| Same 480 cases, 4 schedulers, 0 likely dealbreakers | Same table | `1d2d988edc6e` off, 19 of 480 | Open |
| No operation slows with size faster than stock | External size sweep, `scripts/gate.py` | `d3251c267653` off, 50/50 clear for two seeds, 13/13 targeted repeats at four schedulers | Recheck on main |
| Ordered tables, 100,000 rows | Adjacent keys, prefix with four hits, four one-row pages | 10,315×, 5,582×, 120× | Open |
| Process dictionary, 31,623 keys | Overwrite, erase, insert | 3,355×, 1,436×, 978× | Open |
| Set selection and monitors | 31,623 distinct clauses, remove one monitor among 100,000 | 799×, 704× | Open |
| Mailbox, 100,000 waiting messages | Fresh reference, `gen_server:call` | 45×, 8.7× | Open |

The four historical growth rows above compare retired user instructions in Bloom and OTP 29.1.2 with both JITs on.
Use five alternating pairs per size. Flag a median log-log ratio slope of at least 0.20 over
the last five usable sizes if the last ratio reaches 1.5, doubles the first and at least
three steps rise by 12% or more. The table gives the ratio at the largest usable size.

A complete table has exactly one answer for every case at each scheduler count. Retain the mode check and all 960 rows with the measured commit. Missing or duplicate rows invalidate the result.

Only milestone runs time all 480 cases at each scheduler count against OTP 29.1.2 with its shipping JIT. Subtract stock median time from Bloom median time. Treat at most 1 ms or 5% added time as a wash. Otherwise flag an interactive case at 250 ms added or a batch case at 500 ms. All 960 answers matched on `1d2d988edc6e`. The ten largest overruns crossed their limits in all 70 confirmation pairs. The separate JIT-on experiment reached 0 and 0. Earlier tables used compiled code.

## Operational checks

- Weekly, boot the unmodified application on the current main revision in the isolated
  [acceptance setup](docs/decisions/0002-final-acceptance-test.md). Use one scheduler.
  Compare the application list, registered names, supervision tree and endpoint answers
  with stock on the same machine. Report pass or fail and differences out of each total.
  Report missing coverage separately. Keep the full test suite result separate from boot.
- Run the multi-day soak on one fixed build. Record the revision, compiler, VM identity,
  load, elapsed time, resident memory after warm-up and at regular intervals, peak memory,
  errors, crashes and restarts. Start a new series when the build changes at a milestone.
- Track [each speed item](docs/roadmap.md#open-speed-work) against its last complete table.

## Gate of 0.4

Before issuing a timing verdict, measure stock OTP with its JIT disabled on each measurement
host. Start with messaging (limit 0.909×) and the 100-byte TCP round trip (1.5×).
Record executable identity, runtime mode, scheduler count, workload, repetitions and raw times.
Match those conditions for Bloom. Repeat the baseline after a host or toolchain change.
Keep the milestone table against stock's shipping JIT separate.

[Limits](docs/roadmap.md#the-gate-of-04) apply with one scheduler. Time ratios are Bloom over
stock without its JIT. The first two limits allow 10% over the 0.3 means.
With the generator off, messages measured 1.013969× on `1d2d988edc6e` and 0.922857× on the separate `50d11c603663` prototype. Both missed 0.909×. All 675 answers matched over nine interleaved passes. The other seven rows still need measurements on the current trunk. The older results below are historical comparisons.

| Goal | Measure | M0 | Early M5, JIT on | Experiment |
| --- | --- | ---: | ---: | --- |
| Processes and messages ≤ 0.909 | `bench/vm/run.py concurrent`, geometric mean | 1.17 | 1.199 | Miss |
| Sequential code ≤ 3.41 | `bench/vm/run.py sequential`, geometric mean | 3.48 | 0.680 | Pass |
| Compile Elixir ≤ 2.5 | External compile timing | 2.54 | 1.280 | Pass |
| Peak memory compiling Elixir ≤ 2× stock | External peak memory reading | Unreported | 1.053 | Pass |
| After 20,000 module cycles, last 1,000 use no more memory than first 1,000 | External load, call and purge loop, last over first | Unreported | 1.000 | Pass |
| TCP 100 bytes round trip ≤ 1.5 | External local round trips | 1.69 | 1.601 | Miss |
| TCP 1 GB one way ≤ 1.5 | External local transfer | 1.55 | 1.254 | Pass |
| HTTP page without database ≤ 2 | External request timing | Unreported | 0.870 | Pass |

The two local timing scripts supply samples. For concurrent programs use the one-scheduler
stock column, since the printed mean takes the faster stock result for each program.

## Conformance

| Goal | Measure | Last recorded count, date and commit | State |
| --- | --- | --- | --- |
| All units | `scripts/blood test`, native release and ThreadSanitizer | 419/419 development on `de1a101b` (2026-12-29). All three builds passed 308/308 on `aec062d5224a` (2026-12-28). | Development before push, other builds nightly |
| All generic cases equal to stock | External OTP 29.1.2 comparison | 312/312 in one JIT-off round on `de1a101b` (2026-12-29). Three rounds of 312/312 on `aec062d5224a` (2026-12-28). | One round before push, two nightly |
| Match stock across scheduler changes, code loads and shutdown | Compare [threaded and closed runs](compat/replay/parity.md) at budgets 1 and 37 | 6/6 configurations passed both budgets on `7cc152aa` (2026-12-29) | Repeat closed runs and compare both streams and exit status |
| Reproduce peer handovers and stale close notifications | Compare each [modeled schedule](compat/replay/peer_schedule.md) twice with identical inputs, including expected failures | 42/42 pairs matched on `3e603082` (2026-12-29) | Check [live sockets](compat/replay/README.md#live-handover) separately |
| Replay handovers under load | Reproduce each [closed run](compat/replay/peer_load.md) and verify its scheduler grants | 20/20 records reproduced on `3d524e8e` (2026-12-29). All 10 busy runs took more turns than their idle counterparts. | Track live socket results separately |
| Transfer a closed peer under load | Check [direct and polling modes](compat/replay/peer_load.md#separate-stock-loopback-control) at 1, 2 and 8 schedulers. Require at least 225 ordered transfers per 300 attempts in each cell and no other successful sequences. | Four historical comparisons on 2026-12-29. Bloom passed 24/24 cells and stock failed 24/24. See the [per-mode counts](compat/replay/peer_load.md#loaded-results). | Open. Matched unloaded controls are missing. |
| Account for isolate transfers after cancellation | Check [imported messages and transfer debits](vm/isolate_cancel_quota_tests.blood) for both cancellation routes | 28/28 focused isolate tests on `de1a101b`, including [24 cancellation and work limit combinations](vm/isolate_spelling_tail_tests.blood) (2026-12-29) | Check remaining work and released reservations after each turn |
| Preserve the same timer failure during reduction | Run the [identity and tied deadline checks](compat/replay/timer_prop.md) | 512 masks and 3,024 tied reductions checked on `42942063` (2026-12-29) | Check which observation failed even when diagnostics match |
| Preserve the failing receive when shrinking a history | Run the [mailbox reduction checks](compat/replay/mailbox_shrink.md) with duplicate queries and replay the reduced failure | 20/20 synthetic checks and 34 real histories passed on `b55ef16f`. After the [synthetic duplicate-send checks](compat/replay/mailbox_identity_test.py), 11 guest histories matched stock in both closed runs on `aef959b1` (2026-12-29) | Match the original receive even when two failures print the same diagnostic |
| M6 units, node checks and stress | Three unit builds, node comparisons and stress runs | 357/357 in each build, 585/585 and 408/408, 2026-12-28, `255bcc7fd593` | Separate M6 upgrade passed |
| Same results on unmodified modules | `compat/atomvm/run.py` | 485/485, including 27 library tests, R | Earlier pass |
| No differences in generated library calls | `compat/otp/compare.py` via `vm/check.sh` | 305,800 on OTP 28.5 and 311,900 on 29.1.2, V | Earlier pass |
| Same boot results and compiled files | `compat/otp/boot.py`, `compat/otp/compile.py all` | 92/92 boots, 96/96 and 98/98 library modules, V | Earlier pass |
| Same socket answers and suite outcomes | `vm/check.sh`, `compat/otp/suites.py` | 50,477 and 19,674 steps, 251/251 suite outcomes on 28.5, R | Earlier match |
| Same answers across scheduler configurations | `vm/check.sh` | 12,968,623/12,972,070 calls, 258/300 groups and 772/780 boots, V | All ten checks failed |
| Same OTP suite results | External suite run | 5,584/6,281 equal, 546 different, 151 open, 2026-12-28, `b4db3259745b` | Separate M6 line |

R refers to the [roadmap](docs/roadmap.md) as of `1af7d31a` and V to the [VM report](vm/README.md#result) as of `534f0ef89ff1`. Both describe earlier runs without exact run commits.
