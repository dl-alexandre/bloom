# Moving from Blood 0.0.22 to 0.0.26

## 0.0.23

Use the user cache or set `BLOOD_CACHE_DIR` outside the checkout. Blood refuses
the old package cache inside the repository. The workspace has one external
dependency, the test package `verify`.

The four campaigns in `models/random_tests.blood` count events as a check on
the generated cases. The comment above `campaign` describes 0.0.22. For trial
`i`, [0.0.22](https://github.com/anomalyco/blood/blob/v0.0.22/pkg/verify/pbt.blood#L345)
used `seed + i`. From [0.0.23](https://github.com/anomalyco/blood/blob/v0.0.23/pkg/verify/pbt.blood#L103-L109)
the word is `std.rand.splitmix_word(std.rand.splitmix_mix(seed), i)` to reduce
overlap between campaigns. The release notes, upgrade guide and API diff
do not mention this change.

To separate input generation from execution, append a test in a copy of
the package. For each row and each derivation, start with `tally(ascending)`.
For `i` in `0..CASES`, make `let tape = std.tape.fresh(word)`, call
`play(mut tape, .None, mut sum)` and count true results. Compare every field
of the tally, including `rare`, across releases for the same inputs.

| Seed | Ascending | Old entries / turns / exits | New entries / turns / exits |
| --- | --- | --- | --- |
| 1000000 | no | 401281 / 62597 / 22072 | 398081 / 61548 / 21829 |
| 2000000 | no | 399834 / 62194 / 22095 | 396479 / 60903 / 21790 |
| 3000000 | no | 399612 / 62089 / 22269 | 397946 / 61742 / 21750 |
| 1000000 | yes | 401281 / 62597 / 22072 | 398081 / 61548 / 21829 |

Each row gave these results on 0.0.22, 0.0.23, 0.0.24, 0.0.25 and 0.0.26
in development and on 0.0.22 and 0.0.26 in release. Each run returned true
4,000 times and covered 320,000 operations. All other tallies agreed for
identical inputs. Only the twelve expected numbers changed. The property,
seeds, trial count and rare path minimum stayed in place.

## 0.0.24

Full link-time optimization now requires a recognized driver name. Rename
the Linux wrapper to `linux-clang` so compilation and linking use the same
driver. Its arguments and symbol exports are unchanged.

The release rewrite found no matching symbols. The ownership checker
refused a later mutation of a runtime already passed by `mut` after a
cloned exit or a callback result reached its fields. The diagnostic
`cannot_mutate_immutable_borrow` pointed to the next call, including
`mailbox_take` in `reap` and `end_turn` in `run_by`.

Pass the already cloned exit by move to its only consumer. Keep the
execution callback in a helper that borrows the runtime for one call.
The benchmark host likewise borrows it for one post per helper call.
Each post still has its original assertion and position in the loop.

The checker also reported `[access] unsupported budget` at `doom` in
`Runtime.shutdown`. Keeping the two draining loops together in `end_all`
separates their mutable borrow from the final move of the runtime.
Neither diagnostic is the loop temporary `view_escapes` in #8021.

## 0.0.25

This release has no new rewrite rules. Its fix for #8021 did not remove
the ownership refusals above. The unsplit shutdown still exceeded the
checker budget, so the same source changes remain for this release.

## 0.0.26

The rewrite changed no files and gave twelve notes. The affected packages and enum
variants are absent from this workspace. Its direct dependencies and
capability lists still apply. The original shutdown function now passes
the checker. The exit and callback changes are still needed.

### Pattern audit for #7118

A shorthand field in a pattern always binds a local now. To compare with
a constant or unit variant, use the explicit form `{ LIMIT: LIMIT }`.
Enumerate tracked Blood files with `git ls-files '*.blood'`. Skip comments
and quoted text, pair delimiters and inspect comma-separated fields at
each nesting level. Review the surrounding tokens for `let`, `is`, match
arms and nested payloads. Exclude declarations, constructors and control
blocks. Check the remaining bare names against constant and enum
declarations and review the candidates by file.

The earlier line before and after migration had 325 tracked Blood files,
954 patterns with shorthand and 2,026 shorthand fields. The inventories
agreed after ignoring line numbers. No field collided with a constant
or unit variant. All bind locals and none needed an explicit match.

On M6, both the original and migrated trees had 348 tracked Blood files,
1,000 patterns and 2,119 shorthand fields. All 93 additional fields bind
locals. Nested payloads such as `.Ask { from, number, what: .Collect { minor } }`
were checked at both levels.

On this line termination also borrows the context. For 0.0.24 and 0.0.25
the checker required keeping the pending births and process loops inside
`end_all` too. It returns the counters taken just before those loops.
0.0.26 accepts the original M6 shutdown body unchanged.

### Other changes and open findings

- Ten notes refer to `std.Tape`. These helpers never call `reject` or
  `assume`, so no early return was needed.
- The digest of a nonzero input to `std.hash.wyhash` changed. It selects
  a regex cache slot in `vm/expressions.blood`. Reuse still checks the
  pattern and options. The digest is never exported.
- The timer heap lost its private capacity field. The runtime does not
  rely on its size or exact spare capacity. In Blood's VM, vector
  capacity now tracks growth. The native campaign change predates this.
- Since 0.0.24, error 1 maps to `NotPermitted`. The `posix` helper in
  `vm/cli/main.blood` has no callers in this tree.
- `experiments/run.sh impl_param_in_trait_arg` still expects
  `unbound_impl_param` on line 14. The refusal occurs on 0.0.22 and
  0.0.23. From 0.0.24 the same program builds and exits 5.
  [#1399](https://github.com/anomalyco/blood/pull/1399) lets a call infer
  a type parameter from the trait argument. The 0.0.26 rule against
  unconstrained parameters leaves this case valid. This was the only
  difference among the 38 experiments run on Linux x86-64. Ten more
  are platform specific. The recorded outcomes remain unchanged.
- The nested `match move` refusal in `match_move_result` (#1428) remains.
  The cloned exit and callback cases above still give misleading read
  parameter diagnostics if the call boundaries are removed.
