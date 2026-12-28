# Known differences from stock Erlang/OTP

Each entry needs evidence that stock differs from itself. Entries accept these exact cases only.

## Caused by stock

| Where | What | Evidence that stock is the cause |
|---|---|---|
| `library-28`, `library-29`, 18 rows each | An error in a fun shows one stack frame twice on stock with its compiler | Stock without its compiler agrees with Bloom. Same 18 rows with the same hashes in both runs. Reported as [erlang/otp 12509](https://github.com/erlang/otp/issues/12509). Accepted Dec 27, 11:01. |
| `crypto:parts 59742` | Empty RC4 key | Stock gave four answers in four runs, also for equal copies of the key in one run. Bloom always 3707185753. Accepted Dec 27, 11:01. |
| `regressions-29`, profiler test | Stock passes its own limit of 60 s | All 33,807 calls equal, only stock runs into its limit. Accepted Dec 27, 11:01. |
| Map order, 33 and 34 atom keys | Another order of the same keys | Stock agrees with its own earlier capture on 200 of 240 rows. Accepted Dec 27, 11:01. |
| `crypto:hash_xof` 41808, 60552, 86128 | Line number in the error is one line later on stock | Proven Dec 27: `iolist_to_binary` gives up its turn when at most 100 of 4,000 reductions are left (erl_iolist.c:866-869). When it then fails, stock names the line of the next call. Stock: 3,901 times the right line, 100 times the next one, exactly for a start count of 3,894 to 3,993, on both releases. Bloom always the right line. compare.py of the tree recognises exactly this. |
| `memory_for_what` in the regressions | `{binary,3}` or `{binary,4}` | Stock gave 3 once and 4 in the other runs, Bloom 4 each time. |
| `bare_sockets:names 201` | Address already in use | Both sides use UDP port 65535. Run one after the other with the port held, both answers are equal. A collision of the test, not a difference. |
| Exit while a driver writes (`port`), program `later` | Two orders of the output | Stock shows both orders itself (41 to 42 and 8 to 9 of 50). Bloom shows one of them, or both in another proportion. |
| `.beam` files, order of map keys in metadata, 175 files | Same terms, other bytes | Key order follows the order in which atoms were made. Two stock builds differ from each other in 229 of 2,617 files. |
| `.beam` files, checker data of 5 protocol implementations, clause order of 2 postgrex tables | Open or closed struct type, clause order | Both variants appear on stock. |
| `idle_test` line 97 of db_connection | Fails | Fails 20/20 alone on both sides. |
| Connection lost during a call, `ok` instead of `noconnect` | Timing | Stock against stock: 44 of 280 rounds on 28.5, 39 of 280 on 29.1.2. |
| Extra `nodeup` after a reconnect | Timing | Stock against stock: 4 of 10 and 6 of 10 trials. |

## Differences by design

| Where | What | Why it is harmless |
|---|---|---|
| `.beam` files with an exported regular expression, 80 files | Bloom writes an empty compiled pattern, stock 1,265 bytes for "x" | The pattern's text is in the file and is compiled again at import. Not yet shown: such a file loaded by stock. |
| nimble_pool 1.2.0, order of workers | Stock fails 9 of 20 runs alone, Bloom 0 of 20 | An intermittent extra ping on stock. |
| db_connection 2.10.3, idle ping | Fails 20 of 20 alone on both sides | The test wants strictly rising milliseconds. |
| libcluster 3.6.1, dns_poll_test line 131 | Fails on both sides alike | It asks a public name server, the test network has none. |
| Horde 0.10.0, partition helper, nested supervision | Fails on both sides, not always | Order of node events. |
| `dbg` trace client for a short trace file, two or more schedulers | `{error,noproc}` now and then, 7 of 80 runs on version 5, not seen in 80 on the version before | A race inside OTP's `dbg`: the reader can end before the server links to it. With a pause of 100 ms stock fails the same way in 7 of 8 runs. |
| Lowering the scheduler count while a process is bound to a scheduler that goes offline | Bloom goes on running the bound process, stock lets it wait until the count is raised again | ADR 17, line 24. Stock does not finish two of our own tests because of it (four of four runs, 180 s), Bloom does. 24 of 24 trials each |
| Order in which different port drivers get their last calls at shutdown, several schedulers | `ssfwwws` and two more orders beside stock's `sfswwws` | ADR 17, lines 83 to 85: no order between ports. With one scheduler 32 of 32 as on stock |

## Accepted by decision, not caused by stock

| Where | What | Ruling |
|---|---|---|
| Module reload, 64 rows | Function objects after a refused load | Accepted Dec 27 as a documented difference |
| Module reload, 72 rows | Calls into an older version after a refused load | same |

## Differences of the test host, on both sides alike

`experiments` skips cases that need macOS. Timestamps in warnings differ from run to run on both sides.
