# Bloom is tabled

Stopped on Dec 28, 2026, 08:53 PST. This branch, `wip/2026-12-28-tabled`, holds everything that was not on `main` (`1af7d31a`) at that time.

**Do not merge this branch.** Nothing on it is verified for `main`. Every commit says "WIP unverified" and names its milestone. The last commit but one joins the side lines, so that one branch keeps all of them. It takes nothing from their contents. The files you see are the state of M5 set 2. To go on, check out or cherry-pick the commits listed here.

"Likely dealbreaker" means: a case of our 480-case comparison that is so much slower than stock Erlang/OTP that a user would notice. The goal of M5 is zero of them at one and at four schedulers.

## State

| Milestone | State |
|---|---|
| M0 Linux on `main` | Done and public: `1af7d31a`. Linux on OTP 28.5 and 29.1.2 and macOS passed. |
| M1 A large existing application runs unmodified | Nine of ten parts done, the last one stopped. Results are kept outside this repository. |
| M2 Close version 0.4 | 23 package suites repeated, corrections are part of M4. Gate limits on the M0 tree: 3 pass, messages (1.17, limit 0.91), sequential code (3.48, limit 3.41) and small TCP round trips (1.69, limit 1.5) miss, compile time (2.54, limit 2.5) and 1 GB over TCP (1.55, limit 1.5) are just over. On an early M5 tree 6 of 8 pass, messages (1.199) and small TCP round trips (1.601) miss. Not repeated on the M5 trees below. |
| M3 Compiler for x86-64 and arm64 | Complete Linux run on OTP 29.1.2 passed. Missing: OTP 28.5, macOS. |
| M4 Several schedulers | Complete Linux run on OTP 29.1.2 passed. Missing: OTP 28.5, macOS with several schedulers (memory order on ARM), the long proof (about 13 hours). |
| M5 Speed | Sets 1 and 2 are written and reviewed. Their complete run and the deciding table were stopped. Set 3, the slow paths and the entry trials are listed below. |
| M6 Node connections, tracing, OTP's own suites | Moved onto the end of set 2 and partly checked. Long messages and literals are separate and unfinished. |
| M7 1.0 | Not started. |

## Commits

Each line is a run of commits. `git log --grep "M5 set 2"` and so on lists them one by one.

| Line | Commits | First | Last | Last tree | Built on |
|---|---:|---|---|---|---|
| M3 | 2 | `6382b46027ea` | `45b677bfa4f1` | `56ed87ae610f` | `main` |
| M4 | 1 | `534f0ef89ff1` | `534f0ef89ff1` | `4e84ea4a007c` | M3 |
| M5 set 1a | 13 | `1fb131f9002f` | `156f3f58a8df` | `8bbcccc53dde` | M4 |
| M5 set 1b | 12 | `26f1480132b2` | `7ac9fee6d759` | `985ceb665bb1` | M5 set 1a |
| M5 set 1b documentation | 1 | `0502cbd0f691` | `0502cbd0f691` | `d3014533ab85` | M5 set 1b |
| M5 set 2 | 42 | `c7c79764c8da` | `fda92b6e855a` | `7a17119d984f` | M5 set 1b |
| M6 base | 1 | `9740c1159114` | `9740c1159114` | `e7bbc2ab2fcb` | M4 |
| M6 original | 20 | `644c38bd5074` | `b4db3259745b` | `85fbc141721c` | M6 base |
| M6 corrections | 9 | `aa8d39a651c8` | `e1d97e10a07d` | `70db316f6493` | M6 original |
| M6 large messages | 11 | `f01cdcf68e8f` | `71a0a64ad8a5` | `451546b77a73` | M6 original |
| M6 joined | 4 | `a265e041219f` | `5ac6378e5e4e` | `99bcbe97c70f` | set 2, topic 40 (`ef60900e`) |
| M5 set 3 | 25 | `2d61751b9a6e` | `82fef5165b01` | `b99d9fa686e5` | set 2, topic 40 (`ef60900e`) |
| M5 slow paths | 5 | `f0f484d055fc` | `f4d272eff99e` | `1c734444ef9a` | set 2, topic 40 (`ef60900e`) |
| M6 literals | 4 | `f5c28eb278f7` | `60fccc0783ca` | `4f7ba2c66b93` | set 2, topic 23 (`a346c68c`) |
| experiment, entry into compiled code | 8 | `40b5c78a3a34` | `0361e8740e2e` | `06d82a7a358a` | set 2, topic 23, each alone |
| experiment, free on exit | 4 | `e41f3800406e` | `cd494f8ebc73` | `2d56dbaa7c28` | `dab8142c`, before M0 |
| experiment, binary allocation | 1 | `3975e2bda620` | `3975e2bda620` | `f45c7ac2629a` | free on exit, commit 2 |
| old Linux candidate | 1 | `bff8138ad661` | `bff8138ad661` | `f8b11422082d` | `dab8142c`, before M0 |

Trees named in the notes: `a346c68c` is `3a35ede33217` (topic 23), `fa7fb10f` is `d493f2de8229` (topic 32), `ef60900e` is `2ce7a7fdedd9` (topic 40), `7a17119d` is `fda92b6e855a` (topic 42), `85fbc141` is `b4db3259745b` (M6 original), `70db316f` is `e1d97e10a07d` (M6 corrections), `99bcbe97` is `5ac6378e5e4e` (M6 joined).

## Latest numbers

- **Official count of likely dealbreakers: 2 at four schedulers, 1 at one.** Full table on tree `fa7fb10f` (set 2, topic 32), 960 of 960 rows, no wrong answer. Before the speed work it was 26 and 17.
- Interim: on tree `50d18519` (set 2 before its last corrections, not kept as a commit) all 58 of 58 results of the hard cases were inside the limit, the nearest at 64 % of it. Not a full table, so it does not replace the count.
- Interim: on `ef60900e` the first quarter of the table (244 of 960 rows) had none at both counts. The run was stopped at 288 rows.
- `ef60900e`: 306 of 306 unit tests in both builds, 312 of 312 generic cases equal to stock.
- M6 joined (`99bcbe97`): 357 of 357 unit tests in three builds, 585 of 585 node checks, 408 of 408 stress results.
- OTP's own `emulator`, `kernel` and `stdlib` suites on the M6 original series (`85fbc141`): of 6,281 cases 5,584 equal to stock, 546 different, 151 open.

## In flight and stopped

- Complete run on `ef60900e`: 29 of 46 jobs of the first part and 56 of 140 of the second part had come back. No new difference is confirmed. To look at: three archive comparisons that changed, 18 library rows that match known entries but were not checked against the earlier run, one online test without a result.
- Full 480-case table on `ef60900e`: 288 of 960 rows.
- M6 joined: 552 tracing comparisons, 660 direct answers, the direct regressions and 5,020,128 calls in check mode were about to start.
- OTP's own suites: in the repeats of failed cases.
- M5 set 3: gates had just started. No review yet.
- Slow paths: last checks before the review.
- Literals: units, sanitizers, regressions and stress on the last tree.
- M1: its tenth part.

## Next steps

1. On the end of set 2 (`7a17119d`, or `ef60900e` without the two test-only commits): one complete run (186 jobs) and the full 480-case table. The table has to show 0 and 0.
2. The gate limits of version 0.4 on the same tree.
3. Land M3, M4 and M5 sets 1 and 2. Then bring the documentation commit up to date with set 2.
4. M6 joined: the open comparisons above, one complete run, then land. After that move the large messages onto it.
5. M5 set 3: gates, one review, one round of corrections.
6. Slow paths: finish the checks, one review. Two of them close open faults (below).
7. Literals: move onto the current tree, run what is missing.
8. Before anything goes to `main` on GitHub: complete Linux runs on both OTP releases, macOS once, the long proof, the mention check, and a credit to Erlang/OTP in NOTICE.

## Known open faults

- The process dictionary is a flat list: 20,000 keys take about 5 s, stock 10 ms. Corrected in "M5 slow paths", unverified.
- `ordered_set`, match with only the first part of the key bound: 14 ms against 0.001. Corrected there too.
- A collection after a borrowed request left 100,005 words on the heap. Corrected there too.
- Order of map keys that mix integers and floats.
- External references with two encodings compare unequal. Corrected in M6.
- A process killed inside a dirty native call stays alive until the call returns. Corrected in M6 as far as links and monitors go.
- Subtracting lists of `{tag, {binary, binary}}` takes the slower ordered path.
- `persistent_term` loses sharing inside a term. Replaced values and constants of purged modules are never given back (the second part is what "M6 literals" is for).
- `long_gc` reports and `system_logger` are missing on `main` and M5. M6 adds the first.
- After the first dirty native call at one scheduler, messages cost 31 to 34 % and spawns 14 % more.
- A writer can stall at a busy port. Corrected in M6.
- Two of the 78 planted mistakes (16 and 18) are not caught, because their patterns no longer match the code.

The longer lists are in [wip/LATER.md](wip/LATER.md) and [wip/KNOWN-DIFFERENCES.md](wip/KNOWN-DIFFERENCES.md).

## Dead ends

- A cheaper entry into compiled code: eight trials, the best saved 3.5 % where 10 were needed. Kept as experiment commits.
- Short bursts of the schedulers, and a variant of the fixed place for ready ports.
- Small TCP round trips at 1.6 times stock's instructions: reached 2.32 at one scheduler and 2.61 at four.
- Freeing a heap area at process exit, and a separate budget for new binaries: no accepted gain. Kept as experiment commits.
- Another dispatch of allocations: dropped, not on this branch.
- Translating Erlang to C: only an experiment, not on this branch.

## Credit

Bloom follows the behaviour of Erlang/OTP (Apache License 2.0, copyright Ericsson AB). Some authors of these patches have read OTP's C sources.
