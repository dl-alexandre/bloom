# Opt-in isolates

The embedding host creates an `Isolates` group explicitly. Each member owns a fresh
`Vm` and actor runtime. Code, literals, atoms, registered names, process slots,
mailboxes, binary storage and budgets belong to that member. The CLI and ordinary
`Vm` never create a group. The host chooses which member runs next.

A binding is one way. The host exposes a named process and binds a local name
in another member to it. A guest sends to that name with ordinary Erlang send.
A local relay receives the signal on its own turn. Only the host can install a
route. The destination must still own its name and have the same lifetime.
A reply needs its own binding. Local send success says nothing about eventual
delivery. The host sees a refusal at the relay turn.

Validate the entire value before writing to the receiver. Walk both sides of
each map and cons, including improper tails. Admit only numbers, atoms, nil,
lists, tuples, maps and bit strings. Copy visible bits, translate atoms by
spelling and build maps again under the receiving atom numbering. No process,
port, reference, function, resource or internal pointer crosses the boundary.

Limit processes and queued signals with the actor configuration. Bound each
transfer and reserve its memory and work against the receiver before copying.
Commit one ordinary signal. A refusal leaves no charge, new atom or partial
message in the receiver. On the receiving turn, heap accounting replaces queued storage.
A stopped member releases its runtime and invalidates its routes. Work and
guest memory are checked between turns. One indivisible operation can overshoot
a turn, as in I9. These are logical VM limits, without OS containment guarantees.

Exercise the boundary in `vm/isolate_tests.blood` (I3–I10). Run ordinary VM
tests and stock OTP comparisons with the JIT off to check the default path.

## Using the host

1. Make a group with `vm.Isolates.new()`. Call `create` with an `IsolateLimits`
   for each member. Keep each ID with its group. A stopped ID is never reused.
2. Use `load(id, bytes, path)` for each compiled module in each member. The
   host uses the OTP 29 interpreter and supplies modules explicitly. It has
   no file loader, native libraries, distribution transport or clock driver.
3. Use `start(id, name, module, function)` to register and start an exported
   zero-argument function. For example, start `isolate_probe:pair/0` as
   `worker` in B, then `expose(b, "worker")` and
   `bind(a, "outbox", b, "worker")`. Start `isolate_probe:send_pair/0` in A.
   The same process name can be used in both. The sender sees a local process
   under `outbox`. Only its data messages can cross to the exposed worker.
4. Call `step(id)` for a single turn. It returns `Ran`, `Idle`, `Delivered`
   or `Refused(reason)`. A relay consumes one attempted message on refusal.
   `result(id)` takes the next completed entry's result as display bytes.
5. `unbind(a, "outbox")` ends the relay. Exposing a replacement process
   requires a new binding. `stop(id)` consumes the runtime, returning its
   counters, and removes relays targeting that member from the others.

## Accounting

`processes` includes relays. `messages` caps all queued signals, including
results for the host. Each mailbox has the same cap. Between turns the host
exclusively owns the target, so a free global slot and a live registered
process guarantee space through the final send. `atoms` limits additions
above the initial atom table.

`memory` is a byte budget above the fresh VM. The host adds live process and
message payloads, code, literals, atom entries and names, binary and counter
storage, ETS, timers and persistent terms. It uses logical sizes and excludes
allocator overhead, spare capacity in process heaps and host scratch.
`message_bytes` bounds one expanded copy, including an eight-byte root, the
visible bits rounded to words, and each new atom once. Tree maps reserve the
upper bound from `map_with_limit` because hash paths can change. After sending,
the atom table and queued message own the actual charge. Receiving or ending
the process changes the sum directly, without a release callback.

### Lifetime work

Each member has one `work` allowance shared by all its processes, relays and
host admissions. It never refills. Count input words by rounding each byte
length up to a multiple of eight and dividing by eight.

* A runnable turn costs its reductions, at least one. Shorten the turn to
  the remaining allowance if smaller than `budget` or a passed turn. An idle
  poll is free. A final indivisible charge can still exceed the remainder
  (I9), leaving zero. Runtime counters continue to report reductions alone.
* After resolving the member IDs and rejecting self-bindings, reserve one
  unit plus input words for `load` (file and path), `start` (name, module and
  function), `expose` (name) or `bind` (alias and remote name). The member
  being changed pays, so binding costs the source alone. A short allowance
  leaves the balance and VM untouched. Once admitted, even a failed attempt
  costs its reservation, including a malformed module or a duplicate name.
* In addition to its turn, the sender pays for planning. The receiver pays
  the same amount only on delivery. Charge one per occurrence, including
  the root, plus words for atom spellings, numeric payloads, visible bits
  and map construction (the same upper bound as for memory). Repeated
  atoms pay for each spelling even when already interned.
* Plan within both balances after allowing for the relay's reductions so
  far, at least one. Reserve children together before expanding a container,
  including both sides of every map entry and its construction words. On
  refusal the sender pays for reservations already made, excluding the
  reservation that failed. The receiver spends nothing. Only a complete
  plan can intern atoms or copy data into the destination.

An operation may spend the last unit. At zero, `step`, `load`, `start`,
new bindings in either direction and incoming transfers refuse work.
`expose` returns false. The host can still drain results, unbind or stop the
member. These charges bound logical work. They do not measure elapsed time,
loader expansion, host bookkeeping or cleanup. Module loading can exceed
storage limits within one operation.

[Work tests](../vm/isolate_work_tests.blood) cover short and exact allowances,
shared data, relay refusals, the last turn and cleanup. Run them with
`scripts/blood test --engine native --release -k isolates` with the JIT off.

The [probe](../vm/fixtures/isolate_probe.erl) runs locally on stock OTP with
`isolate_probe:local/0`. The [VM tests](../vm/isolate_tests.blood) run that
same compiled code and exercise bindings. [Runtime tests](../runtime/footprint_tests.blood)
check the memory sum on refusal, receipt and death. Run both with
`scripts/blood test --engine native -k isolates`.
