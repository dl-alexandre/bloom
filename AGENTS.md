# Working on this repository

An experimental actor runtime in Blood. Read `docs/vision.md` for why and
`docs/computational_model.md` for what the words mean before changing `runtime/`.

## Commands

```sh
scripts/install-blood.sh     # once: pinned, checksummed toolchain into .toolchain/
scripts/blood check          # whole workspace; about a second
scripts/blood test           # everything, cached verdicts
scripts/blood test --engine native --release
scripts/verify.sh            # all of the above, the models, the experiments, the comparisons with OTP
vm/check.sh                  # only what compares `vm/` with OTP, about five minutes
scripts/mutate.py native     # faults in the native half, judged by the comparison with OTP; about six minutes, not in verify.sh
scripts/mutate.py inside     # faults in the bookkeeping of the interpreter's fast loop; two minutes, not in verify.sh either
scripts/mutate.py outside    # faults in calls that have to ask the system, such as math:sin/1; a minute, not in verify.sh either
```

`scripts/blood` is the pinned compiler. Blood keeps the workspace store and packages in the user
cache. For a private cache, set `BLOOD_CACHE_DIR` to an absolute path outside the checkout before
installing and keep it set when building. Use the pinned version because the language changes between
releases. `verify.sh` and `vm/check.sh` want OTP 29 and Elixir on `PATH`, and
`compat/atomvm/setup.sh` to have run once. `OTHER_OTP=DIR` adds the modules of OTP 28.

## Rules

- **An invariant is never weakened to make something pass.** `docs/invariants.md` numbers them. A test
  names the ones it covers. If one turns out wrong, change it there, say why, and record an ADR.
- **Every claim needs evidence that can be rerun**: a test, a model, an experiment in `experiments/` or
  a benchmark in `bench/`. Say which. Never write a number nobody measured, and never extrapolate one.
- **`runtime/context.blood` is the trusted core.** Everything that touches a mailbox, the run queue or
  an edge is there. Policy (supervision, retries, engines) stays out of it and uses its public API.
- **The scheduler knows nothing about execution.** `actor.Engine` is the whole boundary. Do not add a
  method to it for the benefit of one engine.
- **C is only in `vm/nif`**, the half of the native interfaces that libraries and drivers see, and in one file of `vm/cli` that keeps the
  first thread free on macOS (ADR 15). It never calls Blood and never writes to a heap (ADR 14).
- **The runtime is pure.** It has no clock, no randomness and no I/O. Time is an input. `caps: []` stops most
  of it at compile time. It allows `std.perf.now_ns()`, a clock that Blood counts as self-measurement, and
  it lets a function declare `needs`. `scripts/purity.sh` looks for both.
- **The goal is a full replacement for the BEAM and ERTS** (ADR 11), not a faster engine for one application. Work that does not
  lead there belongs in another repository.
- **Effort is not difficulty.** A large amount of work is no reason to cut scope, to call something infeasible or to settle for a
  part. Only a measured blocker is: a failing gate, a benchmark miss, or evidence in `experiments/` that Blood cannot do it. What
  is left out names its reason and the stage that will do it.
- **A compiler limitation is a finding.** Write it down in `docs/blood_feasibility.md` with the smallest
  program that shows it in `experiments/`. Do not hide it behind a workaround without a word.
- **No claim of BEAM compatibility** beyond what unmodified `.beam` files have been seen to do.
- **Between processes there are only signals** (ADR 12). Nothing in `vm/` reads or writes another process. What a scheduler writes to is
  in `Core`, what all of them read is in `World` and changes only between turns, and what exists once is described in `vm/shared.blood`, with the order of its locks (ADR 17). A structure that
  only one thread could use is a mistake. After a change there run `compat/stress/run.py`, also on a build with `--tsan`.
- **`vm.core.method()` with a method that changes the core copies all of it** and puts it back. Write a free function and `f(mut vm.core)`.
- **In `vm/`, OTP is right.** A difference from `erl` is a bug or a line in `vm/README.md`, never a test left out. Only what the
  BEAM has built in is written in Blood; everything else is OTP's own module, unchanged.
- **A shortcut in the interpreter must not show** (ADR 16). It spends the same reductions and collects at the same places, and `--plain` turns it
  off. After a change of `fast` in `vm/exec.blood` run `compat/inside/run.py`, and compare cycles with the version before.

## Layout

| Path | What |
| --- | --- |
| `runtime/` | Package `actor`: the runtime, the native state machine engine, the supervisor |
| `guest/` | Package `guest`: universal terms, one process type, a toy instruction set, code versions |
| `beam/` | Package `beam`: reads real `.beam` files |
| `vm/` | Package `vm`: runs them. `vm/cli` is its host: files, clocks, random bytes. `vm/nif` is what native libraries are linked to |
| `regex/` | Package `regex`: regular expressions as `re` has them. `scripts/regex_tables.py` makes its tables |
| `models/` | Finite models checked exhaustively, and the runtime checked against them |
| `experiments/` | Small programs that establish what Blood does, with their expected outcomes |
| `examples/` | Runnable programs using the runtime |
| `compat/atomvm/` | What AtomVM runs, counted: the bar for milestone 0.2. `run.py` measures `vm/` against it |
| `compat/regressions/` | Calls whose answers once differed from OTP's, compared again in each check |
| `compat/literals/` | Programs that replace stored values and purge modules, on OTP and on `vm/`: what a holder reads stays right, and literals stay within twice OTP's |
| `compat/inside/` | Programs that look at their own reductions, memory and collections, run with the interpreter's shortcuts and with `--plain` |
| `compat/stress/` | Programs in which many processes do things at once, with any number of schedulers and on OTP. `scale.py` times them |
| `compat/otp/` | Generated calls and programs with processes, on OTP and on `vm/`. `boot.py` starts OTP itself, `compile.py` its compiler. `functions.py` counts which built-in functions `vm/` has, and `absent.tsv` says when the others come |
| `bench/` | Benchmarks, their Erlang counterparts and recorded results. `bench/vm/terms` measures comparing terms and maps between two builds, and checks them against OTP |
| `docs/` | Design, decisions, evidence |

## Blood 0.0.30, learned the hard way

- Adopt new Blood releases immediately. Update the workspace, installer, package lock and
  trusted push gate together. Follow the [release procedure](scripts/fast-push.md).
- With Blood 0.0.30, finish using an inline slot borrow before rebinding the lent local,
  including in another argument of the same call. Use owned storage for a buffer view
  that would outlive the loan.
- See [the 0.0.26 upgrade notes](docs/blood_upgrade_0_0_26.md) for the campaign seeds, ownership refusals
  and pattern audit. A shorthand field in a pattern always binds a local. To match a constant
  write the pattern explicitly, as in `{ LIMIT: LIMIT }`.
- The trial inputs come from `verify`. Replay both streams against the same model before attributing
  a change in fixed totals to a change in the runtime.

- `self`, `region` and `recur` are keywords. `priv` means file-local for methods, package-wide for
  free functions, so a helper shared between files is a free `priv fn`.
- A function stored in a field must be bound first: `let f = v.step` then `f(x)`.
- One writer at a time per store. Of two compilers working in one directory, one can fail with `source was superseded by a
  newer owner` ([#3159](https://github.com/anomalyco/blood/issues/3159)). Give parallel ones their own: `scripts/blood --db DIR ...`.
- No trait objects, no associated types, no closures in fields. A set of alternatives is an enum or a
  type parameter.
- A trait method cannot be generic over a `fails` row. Return `Result` and bridge with `try body(..)`.
- An `impl` parameter may be inferred from a trait argument since 0.0.24
  ([#1399](https://github.com/anomalyco/blood/pull/1399)). The original
  `impl_param_in_trait_arg` experiment still expects the old refusal.
- The compiler sorts the fields of a struct to save space, but not those of an enum. Put small fields of a payload together.
- Methods of a `priv struct` cannot be called with a dot from another file. Make the struct `pub` and its fields `priv`.
- An enum payload cannot be changed in place through a pattern: take it out, change it, put it back.
- `match move` turns into a borrow when an arm has a pattern inside a payload, like `.Ok(.Go)`, and then
  refuses to move anything out (`view_escapes`, [#1428](https://github.com/anomalyco/blood/issues/1428)). Match the outer value first, the payload in a
  second `match`.
- With `T: ?Discard` (a type that may be `linear`), every path must consume the value. The checker is
  usually right: the first scheduler draft lost a message on an exhausted budget and was refused.
- Free functions of a `?Discard` generic need the bound repeated on each one.
- A trap (overflow, index out of range, `requires`) ends the process with exit code 101 and skips
  `defer`. Detect errors before they become traps. Running out of native stack is worse: signal 11, not
  containable anywhere. Loop over data of unknown depth, do not recurse.
- Only a function named `main` is given host services such as `Stdio`. `blood run` of any other name
  that needs one is refused with `unsupported generics` ([#2735](https://github.com/anomalyco/blood/issues/2735)), so each program has a folder of its own.
- An empty workspace member, one without a `.blood` file, breaks `check` for the whole workspace.
