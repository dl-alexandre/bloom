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
