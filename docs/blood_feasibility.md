# Feasibility

What Blood gives an actor runtime, what it does not, and how far that is from running real BEAM
applications. Every statement about Blood names the experiment that shows it; run them with
`experiments/run.sh`. Details and numbers are in [experiments/](../experiments/README.md).

The measurements below used Blood 0.0.22 (`#609f4152`) on macOS 27.2.1 arm64. That release
described itself as pre-alpha and documented gaps in the ownership checker. The installer now
pins [Blood 0.0.28](../scripts/install-blood.sh) by checksum. See [the Linux upgrade and its reproductions](blood_upgrade_0_0_26.md)
for the changed trial generator and the ownership refusals when a runtime is borrowed again
after a callback or a cloned exit. The shutdown checker limit in 0.0.24 and 0.0.25 cleared in 0.0.26.

## Who guarantees what

| Property | Compiler | Runtime | Nobody |
| --- | --- | --- | --- |
| No use after a move | `use_after_move` | | |
| A `linear` message is consumed on every path | `linear_dropped`, `lost_message` | | |
| A failed send cannot be ignored | `failed_send_returns` | | |
| A typed failure is handled or declared | `unhandled_failure` | | |
| Host services appear in signatures | `undeclared_effect` | | What a program measures about itself does not, by design. That includes a clock, `std.perf.now_ns()`: `caps_miss_perf_clock` |
| A package that declares no capabilities is refused when its functions provide files or a clock | `no_caps_file`, `no_caps_clock` | | It may still ask its caller for one: `caps_allow_needs` |
| An actor cannot reach another's state | The borrow of `Context` | | |
| Arithmetic and indexing never go wrong silently | | Traps: `trap_*` | |
| Stack exhaustion | | | Signal 11, not a trap: `stack_exhaustion` |
| Order, identity, wake-ups, fairness | | This project's code, tests and models | |
| A native step ends | | | Nothing bounds it |
| Operating system isolation | | | No sandbox is involved anywhere |

Two kinds of capability must not be confused. `needs` and `caps` are checked by the compiler over Blood
source. They limit what this code can say, not what the process may do. The operating system
enforces nothing here.

## What Blood does well for this purpose

- **`linear` through generic code.** The runtime takes a message type the compiler will not let it drop.
  This found a real mistake in the first scheduler, and of the deliberate mistakes in
  `scripts/mutate.py` it refuses every one that loses a payload.
- **Moves do not depend on size.** Sending does not allocate or copy, whatever the message holds (`send_moves`). A large struct is copied when it
  moves, though, and `std.mem.swap` copies it three times. The scheduler of `vm/` does that twice in each turn. When what it swaps had
  grown from 80 to 184 bytes, programs with many processes took 6% longer.
- **Typed failures cost little and leave nothing** (`clean_termination`).
- **No collector and no hidden runtime.** Memory is where the program put it.
- **Overflow and bounds checks stay on in release builds.**
- **Checked arithmetic, `zlib`, atomics and shared values are in the standard library.** The `.beam` reader
  needed nothing else.
- **Model checking and property tests** ship with it (`verify`).
- **Refusals usually say what to do.** The exceptions are listed below.

## Limits, and what they did to the design

| Limit | Experiment | Consequence |
| --- | --- | --- |
| No trait objects | `no_trait_objects`, `mixed_actor_table` | One engine type and one process type per runtime. For native actors: one sum type per application |
| No region that outlives a block | `arena_escapes_turn` | A process heap is a vector of words with offsets, ADR [9](decisions/0009-offsets.md) |
| No stack switching for users | `continuations_private` | Actors are state machines or interpreted. No waiting in the middle of a native function |
| Traps cannot be contained in an executable | `containment_needs_library`, `trap_in_pool_task` | Guest errors must be found first, ADR [8](decisions/0008-traps.md) |
| A contained trap leaks and can tear state | `leak_attribution`, `torn_transfer` | Containment is not isolation |
| Workers cannot share a table they write to without a lock per element | `worker_cannot_touch_table`, `claim_is_not_ownership` | Several schedulers need one runtime each and queues between them, or `Unsafe` |
| Loading native code needs `ffi` and `Unsafe`, and nothing checks what is loaded | `dlopen_with_ffi`, `jit_with_ffi`, `address_is_not_a_function` | A JIT is possible, and leaves the safe language. Native libraries run, behind a service that the host provides, ADR [14](decisions/0014-native-libraries.md) |
| An executable does not keep its exports, and no function can take a variable number of arguments | `nif_abi` | The functions that a NIF finds are written in C and linked in, `vm/nif`. On Linux the linker would need `-export_dynamic` for that, which the `ld_flags` of a package refuse |
| A trait method cannot be generic over what it fails with | `trait_generic_fails` | Engines answer a `Result`. The compiler's rule; [#794](https://github.com/anomalyco/blood/pull/794), merged after 0.0.22, words some of its refusals better |
| An enum's payload cannot be changed in place | `enum_payload_in_place` | Take out, change, put back |
| A nested pattern turns `match move` into a borrow | `match_move_result` | Match in two steps. A known defect, [#1428](https://github.com/anomalyco/blood/issues/1428), with a fix proposed in [#1795](https://github.com/anomalyco/blood/pull/1795) |
| Misplaced or misleading refusals | `impl_param_in_trait_arg` | The refusal at the use in [#1181](https://github.com/anomalyco/blood/issues/1181) ended with [#1399](https://github.com/anomalyco/blood/pull/1399) in 0.0.24. The original program now exits 5. Also: a program whose entry is not named `main` gets `unsupported generics` when it needs a host service, [#2735](https://github.com/anomalyco/blood/issues/2735) |
| Two builds in one directory cancel each other | | Parallel builds get a store each. A known defect, [#3159](https://github.com/anomalyco/blood/issues/3159) |
| No type aliases, no formatter | | Long signatures |

Seen while writing `vm/`, and not yet reduced to a small program: a closure that was handed on together with a generic `mut` argument, and a list
that one closure filled and a loop then consumed, passed `check` and were refused by `build`. Smaller programs of the same shape build. Both were written
in another way.

None of these made the milestone impossible. The first three shaped it.

## The gap to the acceptance test

The final test is a large production application, unmodified, that boots and passes its own suite (ADR
[2](decisions/0002-final-acceptance-test.md)). To know what that takes, it was built and booted on official OTP on another machine, and what its
`.beam` files, its dependencies' and OTP's use was counted. **None of them ran on this runtime.** What does run here
is in [`vm/`](../vm/README.md). The application is private, so its own numbers are not in this table.

*Blood* names the findings that bear on a gap: **T** no trait objects, **W** closed world (no native code can be
added safely while running), **L** traps contained only when the VM is a library, **S** no sharing between threads without locks,
**U** needs `ffi` and `Unsafe`. A dash means that no limit of Blood stands in the way, only work.

| | Gap | What the application needs | Here today | Blood | Closed by |
| --- | --- | --- | --- | --- | --- |
| **G1** | Sequential code | Nearly every instruction there is. Floats, big integers, binaries, maps, funs | Runs, as far as 377 tests and 513,000 generated calls show, 305,800 of them of OTP's own library modules | T, L | 0.2: done |
| **G2** | Processes and signals | Hundreds of processes with links, monitors and names before the first request. Selective receive, timers, process dictionary, priorities, aliases | Runs, as far as 81 tests, AtomVM's `gen_server`, `gen_statem` and `supervisor`, 428 comparisons and the start of OTP's own `kernel` and `sasl` show. Priorities have no effect | - | 0.2 and 0.3: done |
| **G3** | Built-in functions | Most of those that OTP and Elixir import. Regular expressions are not optional | 422 of the 469 that OTP and Elixir import. Regular expressions by [an engine written in Blood](../regex/README.md) | - | 0.3, 0.6 |
| **G4** | ETS | All four types, match specifications, heirs | All of it, as far as 120,000 generated calls show, on one core | S | 0.3: done. Several cores: 0.5 |
| **G5** | Code loading and compiling | About a thousand modules at boot. **`mix test` compiles every test file inside the VM** | Loading, replacing, purging, `on_load`. OTP's compiler writes the same files for all of `stdlib` | W rules out native compilation. An interpreter is not affected | 0.3, 0.6 |
| **G6** | Files and sockets | A listener, a database pool | Files, sockets | - | 0.3, 0.4: done |
| **G7** | External programs | Name resolution is one. Shell and database tools | Any number, both ways, as OTP's own tests for ports have it | - | 0.3: done |
| **G8** | The NIF interface | Libraries in C, C++ and Rust. OTP's `crypto` and `asn1` | All 180 functions of the header, and the 110 for drivers. `crypto`, `asn1` and `wx` run unmodified | L, U | 0.3: done. Dirty schedulers: 0.5 |
| **G9** | Cryptography and TLS | `crypto` is OpenSSL behind a NIF. `ssl` and `public_key` are Erlang | `crypto` as OTP ships it | U, by way of G8 | 0.3, 0.4 |
| **G10** | Phoenix, Ecto, Oban | Every application in it starts. `pg`, `global`, `sys`, `persistent_term`, `counters` | The last two | - | 0.6 |
| **G11** | Speed, cores, memory | Its suite takes hours of computing on the BEAM with its JIT | One thread, no JIT | W, S, U | 0.5, 0.7 |
| **G12** | The rest | The seven instructions that OTP 29 has more than 28. Introspection, tracing, calls whose target is only known when they run | None | - | 0.6 |
What the numbers changed:

- **Instructions are the smaller half.** The larger one is hundreds of built-in functions, ETS, sockets and NIFs.
- **The NIF interface is a shortcut, not a luxury.** OTP's `crypto` and `asn1` libraries together use 53 of the 180 functions in OTP
  29's `erl_nif.h`. With these, OpenSSL comes as OTP ships it. Without them, TLS has to be written.
- **The suite is the harder half of the test.** Booting takes a thousand modules. The suite takes the
  whole Elixir compiler, and hours.
- **OTP 29 is the version to aim for.** The `.beam` reader needed a new opcode table for it and nothing else. It agrees with
  OTP's tools on all 1768 modules of OTP 29.1.2 and Elixir 1.20.5.

## What the goal does to the design so far

| | Choices |
| --- | --- |
| **Hold** | Addresses with generations. The node pool and bounded mailboxes. The run queue and budgets. Edges that fire once. Reclamation when an actor ends. The engine boundary. For guests: tagged words, messages as fragments, a collector per process, offsets instead of pointers, two versions of code with counted uses |
| **Changed because of it** | A Blood function per behaviour became one engine of two (ADR 3). Failure values need only `Clone`, since guest reasons are data. Guests can make an address from a number, as `list_to_pid` does, so unforgeable addresses are a guarantee for native actors only |
| **Changed in 0.2** | Exits, links and monitors of BEAM processes are signals behind messages already sent, in the engine and not in the runtime (ADR [12](decisions/0012-one-scheduler-per-core.md)). Selective receive has a queue of its own in the engine. Mailboxes are bounded by memory only |
| **Changed in 0.3** | Native libraries run on a stack of their own and ask the engine instead of calling it (ADR [14](decisions/0014-native-libraries.md)). So the host did not have to become a library under C. A port became a process with a driver behind it (ADR [15](decisions/0015-ports-are-processes-with-drivers.md)) |
| **Must change** | One scheduler becomes one per core |
| **Prevented by Blood** | **Nothing found so far.** Not in the safe language: a JIT, NIFs, several schedulers over one process table. All three have a way around: an interpreter, a half in C, one runtime per core |

## Can it be reached

**By an interpreter: nothing found says no. By native compilation: no.**

Compiling Erlang ahead of time cannot pass the test, however good the compiler. The suite compiles and loads its
modules while it runs, and the Elixir compiler itself has to run in the VM. Others have tried that road:
Lumen was "an ahead-of-time compiler, rather than a virtual machine that operates on bytecode", without code
replacement [10]. As Firefly it listed "support for dynamic code loading" among its non-goals, and was archived in 2024 [11].
Compiled modules can later be added *beside* an interpreter.

Interpreting BEAM code outside Erlang/OTP has been done. AtomVM runs "unmodified, compiled BEAM modules" on
microcontrollers, with a part of the standard library [12]. So the idea is sound. The distance from there to a Phoenix application is
the table above, and [the roadmap](roadmap.md#what-atomvm-leaves-out-and-where-it-comes) says which part of it AtomVM leaves open.

What speaks against it, in order of weight:

1. **What nobody wrote down.** The BEAM's behaviour is defined by its implementation. Hundreds of built-in functions have corner
   cases that libraries depend on. That is work and not a blocker (ADR [11](decisions/0011-replace-the-runtime-of-erlang.md)), but
   a mistake in it is silent. Comparing with `erl`, function by function, is the only defence. In every stage of 0.2 it found mistakes that
   AtomVM's tests had let through.
2. **Speed.** For sequential code, 2.1 times the time of the BEAM's interpreter and 3.9 times that of its JIT, on one core.
   The replacement has to beat the JIT in the end. For processes and messages it takes 0.8 times as long ([numbers](../vm/README.md#speed)). Whether that is enough for a suite that
   takes hours is not known: how much of it is computing, and on how many cores, was not measured.
3. **The compiler under it.** Blood is pre-alpha. The ownership checker has known gaps, and a trap in an executable ends
   everything. Each upgrade can break this project.
4. **What Blood adds is least where the goal is.** Ownership, typed effects and `linear` protect the runtime's own code, and
   did find mistakes there. They say nothing about guest values, which are untyped, copied and collected as on the BEAM.
   The speed of [native actors](benchmark_methodology.md) does not carry over to guests. Reaching the goal would show that
   Blood can carry a VM. It would not show that Erlang programs gain from it.

The cheapest evidence either way is milestone [0.2](roadmap.md#done-02-atomvm-parity).

## Against Erlang/OTP and Pony

| | Erlang/OTP | Pony | This runtime |
| --- | --- | --- | --- |
| Isolation | Private heaps, copying | Types: reference capabilities | Ownership and borrows; private heaps for guests |
| A message is | Copied, "except for refc binaries and literals on the same Erlang node" [1] | Moved (`iso`) or shared (`val`) [5] | Moved, copied or shared (`Shared<T>`) |
| Mailbox | Unbounded, selective receive | "Without intervention, the receiver's message queue grows without bound"; overloaded receivers mute their senders [6] | Bounded, refusal returns the message, first in first out |
| Preemption | By reductions | None: a behaviour "can't be interrupted" [7] | By budget for guests, none inside a native step |
| Failure | Any error ends one process, links and monitors tell others | Errors must be handled inside the behaviour, which "cannot be partial" [8] | Typed failures end one actor, monitors tell others; native traps end everything |
| Supervision | OTP | Not found in the documentation read | One for one, as a library |
| Code replacement | Two versions per module; loading a third ends processes still in the oldest [3] | Not found in the documentation read | Guests: two versions, and a load is refused rather than end a process. Native: none |
| Order | Between a pair: "the order is preserved" [2] | Causal [7] | Total, one thread |
| Memory of a new actor | 327 words, 233 of them heap [1] | About 240 to 256 bytes [7] [9] | [Measured](benchmark_methodology.md) |

What Pony teaches: a type system can replace copying, and does so for many cores at once, which this
runtime does not. What it leaves out is what Erlang is famous for. What Erlang teaches: isolation,
supervision and code replacement are one design, and all three rest on the machine finding errors
itself.

Sources: [1] [Processes](https://www.erlang.org/doc/system/eff_guide_processes.html),
[2] [Processes, reference](https://www.erlang.org/doc/system/ref_man_processes.html),
[3] [Code loading](https://www.erlang.org/doc/system/code_loading.html),
[4] [BeamAsm](https://www.erlang.org/doc/apps/erts/beamasm.html),
[5] [Reference capabilities](https://www.ponylang.io/learn/tutorial/reference-capabilities/reference-capabilities/),
[6] [Backpressure](https://www.ponylang.io/learn/tutorial/runtime-basics/backpressure/),
[7] [Runtime FAQ](https://www.ponylang.io/faq/runtime/),
[8] [Errors](https://www.ponylang.io/learn/tutorial/expressions/errors/),
[9] [Actors](https://www.ponylang.io/learn/tutorial/types/actors/),
[10] [Lumen](https://github.com/bitwalker/lumen), its README,
[11] [Firefly](https://github.com/GetFirefly/firefly),
[12] [AtomVM](https://github.com/atomvm/AtomVM), its README.
