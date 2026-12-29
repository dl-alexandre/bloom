# Project goals

Snapshot of `1d2d988edc6e`, 2026-12-28. Dates below identify records, not necessarily run dates.
A result on another commit stays with that commit. “External” means the measurement script is
absent from this tree or the record does not identify it.

For a deciding run leave `BLOOM_JIT` unset or set it to `off`. An external harness must run
`scripts/gate.py || exit 1` first and keep its output with the table. Set `BLOOM_EXPERIMENT=trial`
to label a separate experiment. Mixed-mode comparisons always print an experiment label.

## Workloads and growth

| Goal | Measure | Record on 2026-12-28 | State |
| --- | --- | --- | --- |
| 480 cases, 1 scheduler, 0 likely dealbreakers | External table, `scripts/gate.py` | `1d2d988edc6e` off, not measured. `d493f2de8229` on, 1 | Open |
| Same 480 cases, 4 schedulers, 0 likely dealbreakers | Same table | `1d2d988edc6e` off, not measured. `d493f2de8229` on, 2 | Open |
| No operation slows with size faster than stock | External size sweep, `scripts/gate.py` | `1d2d988edc6e` on, 10 of 50 grew faster. Off, not measured | Open |
| Ordered tables, 100,000 rows | Adjacent keys, prefix with four hits, four one-row pages | 10,315×, 5,582×, 120× | Open |
| Process dictionary, 31,623 keys | Overwrite, erase, insert | 3,355×, 1,436×, 978× | Open |
| Set selection and monitors | 31,623 distinct clauses, remove one monitor among 100,000 | 799×, 704× | Open |
| Mailbox, 100,000 waiting messages | Fresh reference, `gen_server:call` | 45×, 8.7× | Open |

Growth ratios compare retired user instructions in Bloom and OTP 29.1.2 with both JITs on.
Use five alternating pairs per size. Flag a median log-log ratio slope of at least 0.20 over
the last five usable sizes if the last ratio reaches 1.5, doubles the first and at least
three steps rise by 12% or more. The table gives the ratio at the largest usable size.

The [last complete table](TABLED.md#latest-numbers) had 960 answers equal to stock on tree
`fa7fb10f` (`d493f2de8229`). Neither the partial rerun nor the run of hard cases replaces it.

## Gate of 0.4

[Limits](docs/roadmap.md#the-gate-of-04) apply with one scheduler. Time ratios are Bloom over
stock without its JIT. The first two limits allow 10% over the 0.3 means.
[Results recorded 2026-12-28](TABLED.md#state) cover M0 (`1af7d31a`) and early M5
(tree `68f2ea8c`). Early M5 passed 6 of 8 **as a JIT experiment**. With Bloom's JIT off,
compiling took 2.684× and peak memory passed. The other six rows stopped after two of
three pairs. The complete interpreter gate on `1d2d988edc6e` remains open.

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
| All units | `scripts/blood test`, native release and ThreadSanitizer | 306/306 in each, 2026-12-28, `1d2d988edc6e` | Upgrade passed |
| All generic cases equal to stock | External OTP 29.1.2 comparison | 312/312 in each of three rounds, 2026-12-28, `1d2d988edc6e` | Upgrade passed |
| M6 units, node checks and stress | Three unit builds, node comparisons and stress runs | 357/357 in each build, 585/585 and 408/408, 2026-12-28, `255bcc7fd593` | Separate M6 upgrade passed |
| Same results on unmodified modules | `compat/atomvm/run.py` | 485/485, including 27 library tests, R | Earlier pass |
| No differences in generated library calls | `compat/otp/compare.py` via `vm/check.sh` | 305,800 on OTP 28.5 and 311,900 on 29.1.2, V | Earlier pass |
| Same boot results and compiled files | `compat/otp/boot.py`, `compat/otp/compile.py all` | 92/92 boots, 96/96 and 98/98 library modules, V | Earlier pass |
| Same socket answers and suite outcomes | `vm/check.sh`, `compat/otp/suites.py` | 50,477 and 19,674 steps, 251/251 suite outcomes on 28.5, R | Earlier match |
| Same answers across scheduler configurations | `vm/check.sh` | 12,968,623/12,972,070 calls, 258/300 groups and 772/780 boots, V | All ten checks failed |
| Same OTP suite results | External suite run | 5,584/6,281 equal, 546 different, 151 open, 2026-12-28, `b4db3259745b` | Separate M6 line |

The upgrade reproduced the [earlier unit and generic counts](TABLED.md#latest-numbers) on Blood 0.0.26.
R is the [roadmap](docs/roadmap.md) at `1af7d31a`, 2026-12-27. V is the
[VM report](vm/README.md#result) at `534f0ef89ff1`, 2026-12-28. Both describe older
runs without exact run commits. Check individual failures against the [evidence](wip/KNOWN-DIFFERENCES.md).
