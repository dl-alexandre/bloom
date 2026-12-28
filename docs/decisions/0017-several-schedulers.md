# 17. Several schedulers share memory, and processes move between them

Prepared, December 2026. Follows from ADR [12](0012-one-scheduler-per-core.md), and changes one thing in it.

**Context.** ADR 12 made processes, signals and code so that several cores could use them. Stage 0.5 is to do that with the BEAM's semantics: any process on any
core, moving while it lives, and programs that cannot tell. Safe Blood has no memory that several threads write but behind a `Mutex` that lends it to
a closure, and its own threads are never more than the machine has cores.

**Decision.**

1. **Each scheduler is a system thread with a runtime of its own**, started by C (`vm/nif/schedulers.c`). One more thread is the host's. It does what the loop in
   `vm/cli/main.blood` does between turns. It reads module files before pausing workers to install code.
   A slow disk can delay other host requests and a worker waiting for the host to join a pause.
2. **Schedulers share storage.** `vm/cli/schedulers.blood` copies vector descriptors with `Unsafe`.
   A dirty call can return with a fun created after it left. Its questions borrow current code and literals while
   its original view remains available for unwinding. Each pause with workers away copies rooms, detours, flocks
   (including digests), the flock and export indexes, current, old and missing module maps, and the two JIT
   vectors for exports and lambdas. At 100,000 rooms the entries alone cost 8.4 MB, plus the other tables
   including eight bytes per JIT export and lambda. An update may pause several times. Each writer retains
   its own copies until it next pauses with no workers away.
   The engine and the runtime go on using ordinary vectors, bounds checks included, and stay without `Unsafe`.
3. **Processes live in one table of places** ([`runtime/crew.blood`](../../runtime/crew.blood)). A place has one lock, for its state and its mailbox together. So no wake-up is
   lost, and what one process sends to another stays in order wherever both run.
4. **A bound process uses its assigned queue from its first turn.** Offline schedulers still run bound work.
   Other processes normally join the queue of the scheduler that woke them. Online schedulers can take even
   one unbound process from an offline queue.
   Idle schedulers normally take half of a backlog.
   A [sleeping scheduler](../scheduler.md#several-cores) can also take a lone process waiting behind a long turn.
5. **Code, literals and `persistent_term` change while everybody stands still between two turns.** Machine code is written and given back at the same time.
6. **Atoms, names, timers, long binaries, ETS and port state have their own locks or atomics.** The unit of locking
   for a table can be as small as one part. For a driver the choice depends on its locking flag.
7. **The remaining shared state is in `Common`.** A scheduler sees an empty `core.common` until it takes the lock.
   This guards access to the driver registry, for instance, even when different ports run at once.
8. **Dirty calls use separate workers.** They start on demand. The CPU worker count is the smaller of
   the startup online count and the CPU quota. There are ten I/O workers. In native code they can leave the pause protocol. They rejoin it
   to ask the engine questions. A writer first stops new turns. Questions remain admissible until the other
   awake schedulers have left, so a dirty call can release a library lock they need. The writer then closes
   admission and waits for admitted questions to finish before publication. Changing the ordinary online count
   leaves both dirty pools fixed. With one ordinary scheduler there is one dirty CPU worker.
9. **One scheduler starts with the original run loop and queue.** At the first dirty call the host settles the turn
   and transfers the processes, mailboxes and queues before starting any scheduler thread. It never changes back.
   This keeps the ordinary loop cheap and gives both configurations the same rules for native questions,
   signals and code changes. File requests alone start a file worker without changing the run loop.

**What changes in ADR 12.** It gave each core its own long binaries and copies of others. There is one table now, with atomic counts. A process that moves would have had to take all its
binaries along, and open files, `atomics` and what libraries make are entries in that table, too, and cannot be copied.

**ADR 14 holds as it is.** A process's heap is written by the scheduler that runs it, and nobody else. Compiled code writes into blank words that Blood has added there, and libraries write to no
heap.

## Tables and ports

[ETS](../../vm/tables.blood) reserves 64 consecutive slots when `write_concurrency` is enabled on a non-private
table and space permits. Hash tables route a key by hash. An ordered set starts with a routing slot and one data
range. Busy ranges split and adjacent cold ranges can join. A writer can also move a contended public table
to this layout while nobody has it fixed. A scheduler checks cached names, locations and routing against the
locked state. A stale entry can require another lookup. [Walks](../../vm/table_walks.blood) may visit parts
in succession. An atomic operation holds the parts it needs together.

[Ports](../../vm/drivers.blood) still run one turn at a time per port. The 64 separately locked `Fronts` hold
port records, data, monitor entries and native environments. The lock protects access to those structures.
A per-port driver can run without holding `Common` throughout a callback. Engine requests that need it still
take it. Other drivers keep it for the turn. [ADR 15](0015-ports-are-processes-with-drivers.md) describes
Linux socket readiness and ordering of requests from native threads.

## Who may touch what, and in which order locks are taken

1. Everybody stands still.
2. `Common`.
3. An ETS table or the parts needed together, in increasing slot order.
4. Short locks for a process slot, atoms, names, timers, a run queue, a port partition, the table directory or free binary slots.
   Release the directory before waiting for a table. A writer already holding a table can take the directory lock to publish a move.

Native library callbacks run without engine locks. Their questions take the locks they need. Drivers keep the rules above.
The compiler does not check lock order. ThreadSanitizer can find races on paths that run. A clean run cannot prove lock order or progress.

## Alternatives considered

- *One runtime per core, and copies between them.* Safe Blood throughout. But binaries, tables and resources would have to be asked for across cores, and a process could not move with them.
- *Safe locks around everything.* `Mutex.with` lends to a closure. Every built-in function that uses two things at once would have had to be turned inside out.
- *A lock around the whole engine, given back while code runs.* Every message needs the engine.

**Consequences.** The rules in `vm/shared.blood` are kept by hand. Independent writers can make progress on different parts.
Hot keys and operations that take all parts can still serialize them. The [stress suite](../../compat/stress/README.md)
exercises shared tables. At `halt`, Bloom signals ports separately. Their callbacks can interleave differently from
OTP's, even when each port flushes and stops in order. The [boot comparison](../../compat/otp/boot.py) compares
output for the cases it runs. It cannot establish parity for other programs or schedules.
