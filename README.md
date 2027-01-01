# Bleam

Bleam: a BEAM runtime written in Blood.

Name suggested by @joecrcn.

Bleam uses [Blood](https://github.com/anomalyco/blood) to explore this question.

> Can compile-time ownership, typed effects, native execution and explicit resource management improve
> the actor model while preserving its strongest operational guarantees?

The goal is a full replacement for the BEAM and ERTS, the runtime under Erlang and Elixir. **It is not that yet.** Three milestones are
done. 0.1 introduced the deterministic single-scheduler runtime, tested and measured against the BEAM. 0.2 is an
engine for the modules that `erlc` writes, with processes, links, selective receive, timers and code loading. **485 of 485** tests of
[AtomVM](https://github.com/atomvm/AtomVM) answer as on Erlang/OTP, and so do [305,800 generated calls](vm/README.md#result) of 19 of OTP's own
library modules.

With [0.3](docs/roadmap.md#done-03-otp-itself-and-native-code) an installed OTP boots with this VM in place of `beam.smp`. `ets`, regular expressions, files, ports and OTP's compiler work. OTP's own
`crypto`, `asn1` and `wx` load as they are installed, with their machine code.

**Experimental distribution.** The [fixtures](compat/dist/README.md) are for tests only on trusted Linux IPv4 loopback.
The TCP carrier now uses the kernel's IPv4 listener defaults, including all interfaces
unless restricted. Run it in an isolated network or set `inet_dist_use_interface`
to a trusted local address. The experimental TLS carrier still requires loopback.
Both ends were tested with the same OTP release. The 32-bit frame length counts
the header and data, excluding the length itself. TCP negotiates fragmentation
without an atom cache. Other connections use PASS_THROUGH and versioned terms.
Partial frames accumulate as chunks until complete. A decode rejection
also ends the controller and closes the connection. The sender can still see `ok`
from `erlang:send/3`, and `!` returns the message. Neither confirms delivery.
Node watchers can receive `nodedown`, and unrelated links and monitors on the
same connection can report `noconnection`. The control and payload share a limit of 14 decoded heap words per ETF byte.
[The calculation](compat/dist/README.md#decode-space) includes temporary map pairs and tree nodes.
Queues are unbounded and received atoms remain in the atom table for the life of the VM.
TLS pins one server leaf certificate and uses no client certificates.

Bleam runs processes on [several schedulers](docs/scheduler.md#several-cores) by default.
Use `+S 1` when booting OTP or `--schedulers 1` on a direct invocation for a single scheduler.
In both modes the scheduler chooses the [highest ready priority](docs/decisions/0018-process-priorities.md)
before passing a turn to a local process. [Scheduler settings](vm/README.md#scheduler-settings)
control how long workers look for work before sleeping and when they ask for help.

For one release, the old `BLOOM_*` environment variables remain deprecated aliases for `BLEAM_*`.
The new spelling takes precedence, even when set to an empty value. Use `-proto_dist bleam` or
`-proto_dist bleam_tls` and the `-bleam_public_cert` and `-bleam_peer_cert` options.
The previous carrier and certificate option names also work for this release.

Bleam interprets BEAM instructions by default. Use `BLEAM_JIT=off` for an explicit interpreter run.
On x86-64 and arm64, `BLEAM_JIT=on` enables the [optional JIT](vm/README.md#optional-jit).
The [roadmap](docs/roadmap.md) tracks the remaining OTP dependencies, the interpreter
speed gates and a proposed ahead-of-time tier. See [project goals](PROJECT-GOALS.md)
for measurements and the revisions they cover.

```sh
scripts/install-blood.sh                      # the pinned compiler and one package, checked by checksum
scripts/blood build vm.cli.main -o bleam     # build the Bleam executable
scripts/blood run examples.upgrade.main       # code replaced under a running process
scripts/blood test                            # run the unit tests
compat/atomvm/setup.sh                        # once: builds AtomVM, whose tests are the yardstick
scripts/verify.sh                             # everything, ten minutes or more; needs OTP 29 and Elixir
bench/run.sh                                  # about 10 minutes, on a quiet machine
```

For ARM64 builds on macOS and Linux, Blood requires Apple Clang 17 or newer or
upstream Clang 18 or newer. Set `BLOOD_CC` to select a specific compiler.

It runs on macOS on Apple silicon and on Linux on x86-64 with glibc. On Linux [a few comparisons](vm/README.md) with OTP differ because of OTP
itself.

**The comparison with Erlang/OTP** is `vm/check.sh`. It runs unmodified `.beam` files on this VM and on the installed OTP and fails if an answer
differs. It wants `erl` of OTP 28 or 29 and `elixir` on `PATH`, and the two setup lines above to have run once:

```sh
vm/check.sh                                   # with the release on PATH, about five minutes
OTHER_OTP=/path/to/other/bin vm/check.sh      # with the modules of both releases
```

## What is here

| | |
| --- | --- |
| [`runtime/`](runtime) | Scheduler, mailboxes, addresses, monitors, reclamation, tracing. One-for-one supervisor as a library |
| [`guest/`](guest) | An interpreter as a second engine: one process type and one term type for all actors, guest exceptions, code replacement. A toy instruction set, not BEAM code |
| [`beam/`](beam) | Reads real `.beam` files. Agrees with OTP's own tools on all 1768 modules of OTP 29.1.2 and Elixir 1.20.5 |
| [`vm/`](vm) | Runs them: terms, garbage collection, processes and their signals, an interpreter, an [optional JIT](vm/README.md#optional-jit), built-in functions, native libraries. Its README has the results, the speed and what differs from the BEAM |
| [`regex/`](regex) | Regular expressions as OTP's `re` has them, which are those of PCRE2. Written in Blood |
| [`models/`](models) | Four finite models, explored completely, and the runtime compared with them step by step |
| [`experiments/`](experiments) | 48 small programs that show what Blood guarantees and what it does not |
| [`examples/`](examples) | A pipeline with back pressure, a supervised worker, a live upgrade |
| [`compat/atomvm/`](compat/atomvm) | The yardstick for milestone 0.2: AtomVM's own tests on AtomVM, on OTP and here, and what they need |
| [`compat/regressions/`](compat/regressions) | Calls whose answers once differed from OTP's |
| [`compat/inside/`](compat/inside) | Shows that the interpreter's shortcuts change nothing a program can see |
| [`compat/otp/`](compat/otp) | Over a million generated calls, 647 programs with processes and 78 that OTP starts itself, made on OTP and here and compared |
| [`bench/`](bench) | Benchmarks of the runtime and their Erlang counterparts. [`bench/vm`](bench/vm) times the engine for `.beam` files |

## A taste

```blood
match move cx.send(me.to, move job) {
    .Ok(_) => .Receive
    // Refused, and here the job is again.
    .Err(e) => { hold(mut me, actor.SendError.into_message(move e))
        .Continue }
}
```

`Job` is `linear`: the compiler wants to see where each one ends up. Leave out the last arm's body and the program
is refused. The runtime is generic over such messages, so the same check covers the runtime. Its first
scheduler lost a message when a budget ran out, and did not compile.

## Read next

| Question | Document |
| --- | --- |
| How decisions are made and measured | [design principles](DESIGN-PRINCIPLES.md) and [project goals](PROJECT-GOALS.md) |
| How to try an idea | [research procedure](docs/research_procedure.md) |
| Why, and what for | [vision](docs/vision.md) |
| What an actor is here | [computational model](docs/computational_model.md) |
| What a program can rely on | [runtime specification](docs/runtime_specification.md) |
| Who owns what | [memory model](docs/memory_model.md) |
| Who runs when | [scheduler](docs/scheduler.md) |
| What happens when things go wrong | [failure model](docs/failure_model.md) |
| How code is executed, and could be | [execution engines](docs/execution_engines.md) |
| What is proven, tested and assumed | [invariants](docs/invariants.md) |
| How fast, how large, compared with what | [benchmarks](docs/benchmark_methodology.md) |
| Can Blood carry this, and how far is Phoenix | [feasibility](docs/blood_feasibility.md) |
| What comes next | [roadmap](docs/roadmap.md) |
| Why it is the way it is | [decisions](docs/decisions) |

Working on it: [AGENTS.md](AGENTS.md).

## License

Apache License 2.0, as Erlang/OTP has it: [LICENSE](LICENSE). Tables made from Unicode's data have [a license of their own](regex/UNICODE-LICENSE.txt).
