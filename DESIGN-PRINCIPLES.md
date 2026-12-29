# Design principles

Use these rules to decide what belongs in Bloom. [Project goals](PROJECT-GOALS.md) give the measurements.

- **Replace the BEAM and ERTS as a whole.** Installed OTP, Elixir and packages must run unmodified because callers can depend on any part of the runtime (ADRs [11](docs/decisions/0011-replace-the-runtime-of-erlang.md) and [13](docs/decisions/0013-otp-boots-unchanged.md)).
- **For final acceptance, run the application of ADR 2 unmodified.** It can expose gaps that the individual suites miss ([ADR 2](docs/decisions/0002-final-acceptance-test.md)).
- **Follow Erlang/OTP behaviour, write the code here and credit outside ideas in [NOTICE](NOTICE).** Comparing answers with `vm/check.sh` lets us implement the same behaviour without copying code ([ADR 1](docs/decisions/0001-beam-compatible-vm.md)).
- **Pin [Blood 0.0.26](scripts/install-blood.sh) throughout the stage.** Upgrade only at a milestone. Record the compiler checksums, comparison results and any required [campaign proof](docs/blood_upgrade_0_0_26.md) before changing the pin. Keep a running soak on its original build until a milestone.
- **Keep the code generator off unless `BLOOM_JIT` asks for it.** A deciding run must measure the [default interpreter](vm/README.md#optional-jit), so [scripts/gate.py](scripts/gate.py) separates experiments from gates.
- **Keep [isolates](docs/isolates.md) and [virtual time](compat/replay/README.md) opt-in.** Charge the sender for planning a transfer and the receiver only on delivery. Enforce work limits across the lifetime of each member. A single operation can exceed a turn or storage limit. Use the same seed and explicit inputs to replay one scheduler or [several queues in serial order](docs/replay_multi.md). Check live network events separately because the seed cannot reconstruct kernel readiness.
- **Never edit a test or check to make it pass.** Keeping the original failure visible lets us tell whether the fix worked ([roadmap](docs/roadmap.md#now-04-elixir-sockets-and-the-application), [invariants](docs/invariants.md)).
- **Replay both input streams before changing campaign totals.** Different seeds can change the counts with identical runtime behaviour, so `scripts/check-commits.py` requires a [proof](docs/blood_upgrade_0_0_26.md) in `docs/blood_upgrade_*.md` in the same range.
- **When stock Erlang differs from itself, document the exact cases and evidence.** Keep the original failure, the repeat and the stock control together.
- **Push only to main.** Keep unfinished changes in local worktrees. Fetch and rebase unpublished commits, then push directly once the fast checks pass. If main advances, repeat the checks on the rebased revision. Keep co-author and automation trailers and local handoff files out of history.

## Before every push

Install the hooks with `git config core.hooksPath scripts/hooks`. The [push hook](scripts/hooks/pre-push) accepts a single fast-forward update to main. Follow the [gate instructions](scripts/fast-push.md) for the exact candidate. Land one change at a time. Require the development suite and one JIT-off round of 312 generic cases equal to stock. Record any failed change and continue from the last green commit. Run the [history and campaign checks](scripts/check-commits.py) and review every outgoing patch and message for personal, organizational and private project references. If the head changes, refresh its evidence.

## Nightly checks

Pin one main revision for all four lanes. Count only complete evidence from that exact revision. Run release and ThreadSanitizer units, two more stock comparisons, the full Linux suites on OTP 28.5 and 29.1.2, the 53-step proof and 45 supplemental controls, and macOS. Compare [retired user instructions on 48 cases](docs/nightly-performance.md) with both interpreters on one host. Require a quiet host for wall-clock timing only. Attribute a callback result to an implementation only when independent evidence shows which code path ran. Reserve the complete 480-case timing table for milestones. Report passes, failures, blocked runs and partial coverage separately with the revision. Fix a failure the following day or revert the responsible change with a new commit. [M5 and release criteria](PROJECT-GOALS.md) remain separate from the fast gate.
