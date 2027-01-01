# Execution engines

The long-term goal is a virtual machine that runs unmodified BEAM code. Milestone 0.1 built the runtime under it and two engines
that prove the boundary between them. Neither of these runs BEAM code. A third one does: [`vm/`](../vm/README.md).

## The first two engines

| | `actor.Native<B>` | `guest.Vm` |
| --- | --- | --- |
| A process is | the application's own type `B` | `guest.Process`, one type for everything |
| Behaviour comes from | compiled Blood | instructions loaded while running |
| Unit of budget | one step | one instruction |
| Message | any type, moved | a `Fragment`, copied out and in |
| Errors | `fails` rows and `Result` | guest exceptions: class and reason |
| Purpose | the runtime's tests, services in Blood, an upper bound on speed | the shape a BEAM engine must have |

`Native` needs one Blood type for all actors in a runtime, so an application with several kinds makes a
sum of them. It was the only engine in the first design. It cannot be the only one: a VM meets
behaviours and data shapes that did not exist when it was compiled.

## One representation for every process

Everything that makes up a process, and where it is kept:

| Part | Where |
| --- | --- |
| Identity, mailbox, lifecycle, edges | `Slot`, in the runtime. The engine does not own these. |
| Budget | `Context`, for one turn at a time |
| Instruction pointer | `at`: a loaded *version* and an offset in it |
| Registers | `r`, 8 terms |
| Stack | `stack`, `returns`, `handlers` |
| Heap | `heap`, one `Vec<u64>` |

Every value is a `Term`, one tagged word: small integers of 60 bits, atoms and `[]` in the word, lists,
tuples and addresses as offsets into the heap. The BEAM's scheme is the same except that its pointers
are addresses. Offsets survive a heap being moved and cannot reach outside it, so `guest/term.blood`
needs no `Unsafe`.

Compatible with a BEAM engine: the tagging scheme, messages as self-contained fragments, a copying
collector per process, atoms as table indices, the stack inside the process. Not enough for one:
no floats, binaries, maps, funs, references, ports or bignums; one stack for values and another for
return addresses; no generations in the collector; a register file of 8.

## Guest errors are values

`badarith`, `badarg`, `badmatch`, `undef` and `system_limit` are found by looking before the native
operation that would trap. A division checks for zero. An addition uses `checked_add` and then asks
whether the result still fits a small integer. An element access checks the tag and the size. The
result is a guest exception with Erlang's three classes. A `Try` catches it with both stacks restored,
or the turn ends with `Raised` or `Exited` and the actor's monitors hear why.

Instructions are verified once, when loaded: register numbers, jump targets, and that execution cannot
run off the end. After that the interpreter needs no such checks to be safe from bad code. What it still
detects while running, a `Return` without a `Call`, is a `Fault`, which no guest handler sees.

`Fault` is for defects found *before* they did harm. It is not where a caught trap goes. See
[failure model](failure_model.md).

## Module registry

Implemented small in `guest/code.blood`, to be sure that the design holds.

- **A code reference is stable.** `Place { version, ip }` names a loaded version, not a module and not an
  address. A process, a return address or a handler keeps meaning the same code after any load.
- **Two versions at most**, current and old, as in Erlang. Loading makes the new one current and the one
  before old. If an old one is still in use, the load is refused (`OldInUse`).
- **External calls resolve when they run**, through the current version. Local calls stay in their version.
  So a server that loops through `?MODULE:loop()` moves to new code at that call, and one waiting in
  `receive` finishes its round in the code it is in.
- **Purging is safe because uses are counted.** Each place in each process counts one. A purge with a count
  above zero refuses. `terminate` gives counts back, so killing the process also releases the code.
  Erlang finds users by scanning every process. Counting costs an increment on each call, scanning
  costs a pause at purge time.

Left out of the experiment, needed for the BEAM: funs, which refer to code from inside terms and
messages, so a purge must find or count those too; `code:purge` semantics that kill lingering processes
(policy, on top of the count); an export table updated in place, so that an external call is one
indirection and not a search; `on_load`; literals owned by a module and referenced from process heaps,
which must be copied out before a purge.

## The way to the BEAM

The third engine, `vm.Vm`, beside the other two. In the order that makes each step testable against
Erlang/OTP itself:

1. Read `.beam` files. Done: [`beam/`](../beam/README.md).
2. Translate generic BEAM instructions into an internal form, as the BEAM's own loader does. Done: [`vm/`](../vm/README.md).
3. Interpret sequential code and compare results with `erl`. Done for what AtomVM's sequential tests need.
4. Add processes: this runtime, plus links, exit signals and selective receive.
5. Add built-in functions until `kernel` and `stdlib` start.

The [optional JIT](../vm/README.md#optional-jit) runs inside `vm.Vm`. Generated code uses the
same process heap, stack and reduction budget as the interpreter. When a guard fails, it returns
the instruction to the interpreter with its arguments intact. The interpreter is the default.
On x86-64 and arm64, `BLEAM_JIT=on` enables compilation when modules load. Return
addresses still name instructions in a module version, so a suspended process holds
no address into executable memory. With [several schedulers](scheduler.md#several-cores),
changes to the code and its executable pages take place while the workers are paused
between turns (see [ADR 17](decisions/0017-several-schedulers.md)).
Calls through exported funs check the live target before entering a built-in.
If tracing or code replacement changes that target, the ordinary call path
still has the original arguments.

Compiled code can read an aligned byte, test several literal keys in one
map pattern and compare tuples that contain maps. A scheduler can keep
addresses of immutable shared binaries between calls. A view of a writable
binary goes through the built-in so that only the original can append to it.

The two paths may collect at different points. The [comparison](../compat/jit/reductions.py)
subtracts the reductions actually charged for collections from the total.
The remaining work must agree, even on a short turn.
