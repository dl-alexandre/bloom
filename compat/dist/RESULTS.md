# Distribution results

The [comparison guide](README.md) gives the commands and [ownership
notes](OWNERSHIP.md) describe the six controlled transitions. The base
was `f26cb6906025847b9d12ca13a3ad988b9a35f024`. The single-scheduler port
passed 15 stock controls and 45 substitutions per release, with 267
matching observations on each. PubSub alone was omitted because Elixir
and the compiled library were unavailable.

## Final comparisons

Each release ran with Bloom on one, two, eight and the default 16
schedulers, each with the JIT off and on. Stock always used two schedulers.
The stock client and server established a fresh reference for each case.
The three columns show the client first. Only completely matching
substitutions contribute observations or recovery markers.

| Suite and OTP | Stock controls | Bloom/stock | Stock/Bloom | Bloom/Bloom | Observations |
| --- | ---: | ---: | ---: | ---: | ---: |
| Distribution 28.5 | 120/120 | 120/120 | 120/120 | 120/120 | 2,136 |
| Distribution 29.1.2 | 120/120 | 120/120 | 120/120 | 120/120 | 2,136 |
| Recovery 28.5 | 56/56 | 55/56 | 55/56 | 56/56 | 1,048 |
| Recovery 29.1.2 | 56/56 | 56/56 | 56/56 | 56/56 | 1,056 |

All 352 references were valid. Of 1,056 substitutions, 1,054 matched,
with 6,376 observations. Each difference was in `writers` on OTP 28.5
with the JIT on. With eight schedulers Bloom was the server. With the
default count Bloom was the client. Stock produced `duplex, closed, again,
done`. Each affected client produced only `duplex`, observed disconnection,
then received an extra nodeup in the 100 ms quiet window (line 70).
Three repeats per configuration produced 8/9 matches with eight schedulers
and 9/9 at default. The extra nodeup recurred once with two Bloom peers
at eight schedulers. No rerun replaced an original result.

## Investigation

A separate diagnostic identified an automatic connection request by the
stock client. With two instrumented Bloom nodes, the OTP global lock
process issued a send or monitor to the remote global name server after
disconnection. It triggered a new handshake and nodeup. When the reconnect
happens earlier, the probe can also fail at line 86 because a send with
`[noconnect]` no longer returns `noconnect`. Neither assertion was relaxed.

A stock-only diagnostic on 28.5 delayed the first disconnect until
198.5 to 204.3 ms after nodeup, in 0.2 ms steps, around the global
locker's 200 ms timer. It made no changes to the emulator, OTP modules,
assertions or deadlines. Of 30 stock pairs, 26 completed, two saw the
extra nodeup (200.7 and 201.1 ms) and two failed the noconnect assertion
(200.9 and 201.7 ms). These invalid references are outside the matrix.
This reproduces both symptoms on stock. The original failures were
uninstrumented, so their precise initiators remain unknown.

A separate deferred spawn probe tested demonitor with flush and info before
the reply. Stock returned false, kept the monitor and delivered DOWN.
The initial port returned true and lost DOWN, leaving an edge. The fix
preserves pending monitors. All four pairings now give the stock result on
both releases.

## Runtime checks

* Workspace and purity checks passed. All 235 unit tests passed, including
  three new tests. The four distribution unit tests also passed with
  ThreadSanitizer.
* All six controlled cases passed in 16 configurations, giving 96/96
  normally and 96/96 with ThreadSanitizer. The latter recorded 128 handle
  allocations and 128 matching closes. No net socket increase or EPMD
  registration remained at the retirement barrier.
* One generated seed produced 272 results per release, compared at
  1, 2, 8 and 56 schedulers with both JIT settings. Both releases matched,
  as did the instrumented run on OTP 29. The compiler comparison on OTP 29
  matched all 57,600 calls across 20 modules.

These runs cover isolated IPv4 loopback, same-release peers and a pinned
test certificate. They exclude a long fault campaign and mixed releases.
