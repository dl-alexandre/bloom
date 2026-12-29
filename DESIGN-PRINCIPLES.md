# Design principles

Use these rules to decide what belongs in Bloom. [Project goals](PROJECT-GOALS.md) give the measurements.

- **Replace the BEAM and ERTS as a whole.** Installed OTP, Elixir and packages must run unmodified because callers can depend on any part of the runtime (ADRs [11](docs/decisions/0011-replace-the-runtime-of-erlang.md) and [13](docs/decisions/0013-otp-boots-unchanged.md)).
- **For final acceptance, run the application of ADR 2 unmodified.** It can expose gaps that the individual suites miss ([ADR 2](docs/decisions/0002-final-acceptance-test.md)).
- **Follow Erlang/OTP behaviour, write the code here and credit outside ideas in [NOTICE](NOTICE).** Comparing answers with `vm/check.sh` lets us implement the same behaviour without copying code ([ADR 1](docs/decisions/0001-beam-compatible-vm.md)).
- **Keep the code generator off unless `BLOOM_JIT` asks for it.** A deciding run must measure the [default interpreter](vm/README.md#optional-jit), so [scripts/gate.py](scripts/gate.py) separates experiments from gates.
- **Never edit a test or check to make it pass.** Keeping the original failure visible lets us tell whether the fix worked ([roadmap](docs/roadmap.md#now-04-elixir-sockets-and-the-application), [invariants](docs/invariants.md)).
- **Replay both input streams before changing campaign totals.** Different seeds can change the counts with identical runtime behaviour, so `scripts/check-commits.py` requires a [proof](docs/blood_upgrade_0_0_26.md) in `docs/blood_upgrade_*.md` in the same range.
- **When stock Erlang differs from itself, document the exact cases and evidence.** Changing Bloom to match one run could break the next ([known differences](wip/KNOWN-DIFFERENCES.md)).
- **Only verified work goes to `main`.** Keep unverified work on `wip/` branches so a partial run cannot stand for a complete one ([landing checks](TABLED.md#next-steps), `scripts/verify.sh`).
- **Keep co-author and automation trailers and `HANDOFF.md` out of commits.** The project keeps credits in [NOTICE](NOTICE) and checks new history with `scripts/check-commits.py BASE..HEAD`.

Install the local message and file check once with `git config core.hooksPath scripts/hooks`.

Use the last published commit as `BASE` in `scripts/check-commits.py BASE..HEAD` or `BLOOM_BASE=BASE scripts/verify.sh`.
