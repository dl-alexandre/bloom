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
