# 12. One scheduler per core, and nothing between processes but signals

Accepted, December 2026. Follows from ADR [11](0011-replace-the-runtime-of-erlang.md). ADR [17](0017-several-schedulers.md) carries it out, and changes point 7: there is one table of long binaries for all.

**Context.** Milestone 0.2 gave the engine for `.beam` files its processes. It runs them on one core. Stage 0.5 is to run them on
all, and by then thousands of lines depend on how a process, a mailbox and a heap look. The BEAM went the hard way: it was written
for one core, and got locks later. So the structures were made for several cores now, although only one uses them.

What Blood allows decides much of it. Safe Blood has no shared memory that two threads may write, except behind a lock
(`worker_cannot_touch_table`, `claim_is_not_ownership`). It does let many threads read one value that nobody changes, and it lets a value
move from one thread to another.

**Decision.** Every core gets a scheduler of its own, with everything it writes to. What all of them need is only read. Processes
reach each other by signals and in no other way.

| | Who has it | Changes |
| --- | --- | --- |
| **World**: instructions, constants, functions, modules | All, read only | Between turns, when a module is loaded |
| **Core**: registers, literals, long binaries, timers, tables, memory of processes that ended | One scheduler | During turns, only its own |
| **Process**: heap, stack, inbox, links, monitors, flags | Whoever runs it | In its own turn, only by itself |

`experiments/cores_share_a_program` is this in small. Two cores run one program and exchange messages, and the compiler refuses the
version in which a core changes the program.

## What follows

1. **A process is plain data between turns.** It holds no pointer into the scheduler that ran it last, so it can go to another.
2. **Every effect on another process is a signal in its mailbox**: messages, links, monitors, exits, names, suspending. There is one
   function that sends them, `signal` in [`signals.blood`](../../vm/signals.blood). With several cores that is the place where a
   signal changes cores. Signals of one process to another arrive in order, as Erlang promises.
3. **Asking is a signal, too.** `process_info/2`, `is_process_alive/1` and `register/2` with another process send a question and wait.
   The answer comes after everything that was sent before the question, so nobody sees a state in between.
4. **A signal to a process that has ended is answered in its place.** A link gets an exit signal, a monitor a `'DOWN'`, a question
   `undefined`. A process that ends answers all that is still in its mailbox in the same way.
5. **Links have a version.** Each of the two processes keeps its half. Both may link and unlink while signals of the other are on
   their way, and must agree afterwards. A change gets a version higher than any that this process has seen, and the higher one wins.
6. **Messages are copies in one piece of memory**: the words, then the bytes of short binaries, then the numbers of long ones. A receiver
   takes them into its heap by appending and moving offsets (ADR [9](0009-offsets.md)).
7. **Binaries of 256 bytes and more live outside the heaps**, in a table of the scheduler, with a count. The count is not atomic.
   What goes to another core will take the bytes along if nobody else has them, and a copy otherwise.
8. **Collections have two generations.** What survived one collection stays where it is until as much again has survived. A process
   still collects alone and stops nobody.
9. **Timers belong to the core.** A process has at most one alarm for its `receive`.
10. **Suspending waits for the end of a turn.** The other process says when it does not run any more.

## What 0.5 has to add

- Threads, a queue between each pair of cores, and the choice of when a process moves.
- A new `World` for each load, while others still read the old one. `std.sync.Shared` can do that. Loading a module will then have to
  wait until every core has the new one.
- Names, and tables that several processes write to, behind locks.
- Atoms and literals: each core has its own copy of a list that only grows.
- Run queues by priority. `process_flag(priority, _)` only remembers the value today.

None of this changes what a process, a message or a heap looks like. That is the test of this decision, and it is open until 0.5.

## How it was checked

- **Links were wrong at first.** The first design counted versions for each link, and forgot the count together with the link. A
  search through all orders of four calls on each side found two processes that disagreed for good. Random tests had not. The search is
  now a test, [`link_tests.blood`](../../vm/link_tests.blood), and the version counts per process.
- **Processes take turns at other places**: the comparisons with OTP also run with turns of 7 instead of 4000 reductions.
- **Long binaries are counted** at the end of a program that sends, stores and drops thousands of them. None may be left.
- Twelve deliberate mistakes in collections, urgent messages and links are all noticed by the unit tests (`scripts/mutate.py`).

## Alternatives considered

- *One table of processes behind locks, as in the BEAM.* A lock for each process and each signal, also on one core, and no
  help from the compiler. It would be `Unsafe` throughout.
- *One runtime per core, processes never move.* Simpler, and one core can be idle while another has too much. Kept as the first
  step of 0.5.
- *Shared heaps or shared messages.* Pony shows what they can bring, for programs whose types say who may read. Erlang's terms do not
  say it.
- *Counting long binaries atomically, as the BEAM does.* Sending one to another core would be cheap and everything else dearer.
  To be measured at 0.5, with real programs.

**Consequences.** Reading a table of another core or a name costs a lock in 0.5. A long binary that many cores read exists once per
core. And the engine is larger than one for a single core would have been: signals and questions instead of plain writes. What that
costs is part of [the numbers](../../vm/README.md#processes-and-messages). On one core starting processes and sending messages takes 0.82 of
the BEAM's time, over fifteen programs. The BEAM pays for several cores there, and this VM does not yet.
