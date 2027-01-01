# Distribution comparisons

See [results and differences](RESULTS.md) and [ownership and lock order](OWNERSHIP.md).
Read the [distribution limits](../../README.md#bleam) before running these tests.
Both carriers use OTP's handshake and separate ETF control and payload terms.
TCP can negotiate fragmentation without an atom cache. TLS requires OpenSSL 3
and retains PASS_THROUGH. Use an isolated test network.

With fragmentation, the TCP writer emits a normal header or a first fragment
containing the whole control. A continuation decrements the fragment ID.
A small ordinary send from another process at the queue head can go between
fragments. The receiver keeps slices by sequence until the last part arrives.
Disconnect discards incomplete sequences. Transport notifications do not
carry the sequential trace of the application that woke the controller.

The wire_trace fixture uses an isolated registered receiver and a sender.
Run server/0 on the receiving node and client/1 with the peer node name and
the expected explicit exit behaviour. Use plain_exit for an OTP sender and
traced_exit for this VM. The probe checks selective receive, the serial and
flags, a large payload, linked exits, an alias, a monitor and a remote spawn.

## IPv4 and node names

Use a private network namespace for comparisons. Without a configured
interface the TCP listener uses the kernel default and can accept connections
on all IPv4 interfaces. Set the kernel parameter `inet_dist_use_interface`
to restrict it. The carrier delegates name lookup, address selection,
`inet_dist_listen_min`, `inet_dist_listen_max`, `inet_dist_listen_options`
and `inet_dist_connect_options` to the installed kernel. The TLS fixture
uses its own loopback listener.

Run `python3 compat/dist/public.py OTP VM --schedulers 2 --jit off` alongside
the paired comparisons. This checks startup, names, options and local calls
using a private name file. The dynamic pair checks assignment by a peer.
The channel, sized and backpressure cases compare the process controller
API, including queued data before handler registration, byte counts and
a nonblocking send to a busy connection.

## Decode space

The 32-bit frame length excludes the four-byte length itself. It includes
the distribution header and unversioned terms, a continuation header and data,
or one PASS_THROUGH byte and the versioned terms. Partial frames accumulate as chunks until complete.
A decode rejection
also ends the controller and closes the connection. The sender can still see `ok`
from `erlang:send/3`, and `!` returns the message. Neither confirms delivery.
Node watchers can receive `nodedown`, and unrelated links and monitors on the
same connection can report `noconnection`. Queues are
unbounded and received atoms remain in the atom table for the life of the VM.

The control and payload share a limit of 14 decoded heap words per ETF byte.
It applies to uncompressed terms. For a term of B bytes, bound its heap use by
14(B − 1) words. Leave the first tag byte to its parent. The table charges
each parent for its own bytes after the tag and one tag per child. The last
column bounds words divided by these charged bytes. The middle column gives
the minimum complete wire size before the version byte, with n elements,
pairs, digits or bytes as appropriate. Child allocations are counted separately.

| Term | Minimum bytes | Own heap words | Ratio at most |
|---|---:|---:|---:|
| Nil, small integer, integer, atom | 1, 2, 5, 2 | 0 | 0 |
| New or old float | 9 or 32 | 2 | 1/4 |
| Small or large big integer | 3+n or 6+n | 0 if immediate, else ≤1+ceil(n/8) | 1 |
| Binary or bit binary | 5+n or 6+n | 8 or 12 | 12/5 |
| Small or large tuple | 2+n or 5+n | 1+n | 1 |
| Native record | 10+3n | 18+5n | 2 |
| String | 3+n | 2n | 2 |
| List including tail | 6+n | 2n | 2 |
| PID, port (oldest forms) | 12, 8 | 2 local or 4 foreign | 4/7 |
| Reference, 1 to 5 numbers | 6+4n | 2 or 3 local, 4+ceil(n/2) foreign | 5/9 |
| Export | 7 | 3 | 1/2 |
| Closure with n free variables | 48+n | 2+n loaded, 17+n otherwise | 1 |
| Flat map | 5+2n | 3+4n | 2 |
| Map tree | 5+2n | ≤5+28n | 14 |

A map keeps 2n scratch words and 2n final key and value words. The tree adds
three words for the map and two for the root header and bitmap. Each non-root
node costs three more including its parent pointer. At any one of 16 levels
(including the final collision buckets) such nodes have disjoint sets of at
least two entries, so there are at most 8n nodes below the root. This gives
5+28n words for 4+2n charged bytes. When the remaining space is tight, Bleam
counts the actual shared hash prefixes before building the tree.

Each version and root tag leaves room for a root slot and the result wrapper
(three tuple words and at most two list words). At most 16,777,215 ETF bytes
therefore allow 234,881,010 heap words. This is a ceiling, never a reservation.
Binary data is separate and bounded by the bytes in the frame. Gap records,
entry arrays and integer limbs are also linear in the input size.

## Comparing the releases

Use the pinned Blood compiler with the workspace cache, Clang, OpenSSL
development libraries and an OTP installation containing erlc, kernel
headers and the matching release's emulator helpers. Keep compiler stores
separate for concurrent builds. Build the CLI with
`scripts/blood build vm.cli.main -o .cache/vm`.

For each OTP root, substitute its directory for `OTP`. Repeat with
`--schedulers 1`, `2`, `8` and `default`, and `--jit off` and `on`. The
default omits the scheduler argument for Bleam. Stock always uses two.
Each pair has a fresh temporary directory and private loopback EPMD.
The runner compiles both the probe and carrier with the selected release.

```sh
python3 compat/dist/run.py --otp OTP --vm .cache/vm --schedulers 2 --jit off \
    --cases base wrong hidden order duplex tick spawn edges absent crash global pg rpc tls untrusted
python3 compat/dist/resilience.py --otp OTP --vm .cache/vm --schedulers 2 --jit off
```

In the same isolated network, run
`python3 compat/dist/run.py --otp OTP --vm .cache/vm --jit off --aliases`
to check the one-release compatibility options. Two Bleam nodes compare the
current and deprecated TCP and TLS settings, including rejection of a mismatched
certificate. A separate TLS pair supplies both spellings with unusable paths
for the old options to check that the new ones take precedence. These pairs
are separate from the stock comparisons.

`SLOW=n` in the environment multiplies the time limits of `run.py`, `resilience.py` and its client, and `conformance.py`.
Use `SLOW=10` for a VM built with `--tsan`, which on a busy machine needs longer than the normal limits.

For all cases, omit `--cases` and supply `--elixir ELIXIR --pubsub EBIN`
with an Elixir installation and compiled Phoenix.PubSub 2.4.1. The other
cases and all recovery tests run without Elixir.

Stock client and server (`ee`) establish the reference. Bleam takes the
client role (`be`), server role (`eb`) and both (`bb`). A truncated reference
cannot pass. The probe checks ordered results, exits and liveness.
[Recovery](RESILIENCE.md) also checks the identities of EPMD registrations,
restarts and delivery within acknowledged connection lifetimes. Inspect
each failure separately, including an invalid stock reference.

## Reproducing forced transitions

```sh
scripts/blood check
bash scripts/purity.sh
scripts/blood test --timeout=180
scripts/blood test --tsan -k 'distribution SMP' -k dist_flags --timeout=120
python3 compat/dist/smp.py --otp OTP --vm .cache/vm --jit off
```

The last command runs all six transitions at 1, 2, 8 and the default
scheduler count. Repeat with `--jit on`. It uses a test kernel, controlled
frames, an actual TLS listener, a private EPMD and Linux descriptor checks.
Use a fresh disposable source copy with its own compiler store for the
following commands. Only that copy emits allocation and close markers.

```sh
python3 compat/dist/audit.py .
scripts/blood build vm.cli.main --tsan -o .cache/vm-audit
python3 compat/dist/smp.py --otp OTP --vm .cache/vm-audit --audit --jit off
python3 compat/dist/smp.py --otp OTP --vm .cache/vm-audit --audit --jit on
```

The audit requires eight distinct handles and exactly one matching close
for each before shutdown. An unexpected signal, failed scheduler move,
outstanding registration, leaked socket, missing marker or nonzero exit
fails the run. Only result markers are read from the emulator.

## Conformance probes

Run from the workspace root with the two OTP roots in turn. The local
controller uses no socket. It compares each event with a fresh stock
emulator, including the recipient of each EXIT. The local ETF sample is
written by a separate instance so it cannot be mistaken for the reader's
own format. Only the disposable carrier is compiled with all exports.

```sh
python3 compat/dist/conformance.py OTP .cache/vm
python3 compat/dist/limits.py
```

In a disposable source copy, run `python3 compat/dist/interleave.py`
and then `scripts/blood test -k 'distribution SMP node identity'` to
schedule a kernel reset immediately after the first identity load.
The two unlink tests use an outside turn to put the unlink between
posting the signal and receiving it, including when the peer is gone.


For the size probes compile `sizes.erl` with `+deterministic`. Use the same
private EPMD and node setup as `run.py`, substituting `-s sizes server CASE`
and `-s sizes client CASE`. Run `original`, `cells`, `bytes`, `bits` and `tree`
with stock at both ends and with Bleam at either end. The last four fill a
16 MiB PASS_THROUGH frame in both directions. Run `over` for a frame one
byte larger, across the old limit. The node names in the runner
have equal lengths. The client must report a successful send, delivery and
return of the same term.
