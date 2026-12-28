# Computational model

What an actor is here, in the fewest parts that still explain everything else. The code follows these
definitions: `runtime/types.blood` is the vocabulary, `runtime/context.blood` the transitions.

## What is primitive

Eleven candidates were considered. Six survive.

| Candidate | Verdict | Why |
| --- | --- | --- |
| Actor ID | **Primitive**: `Pid` | A name for one life. Nothing else can say "this one and never its successor". |
| State | **Primitive**: the process, opaque | The model needs only that it is owned by one actor and that an engine can advance and dispose of it. |
| Message | **Primitive**: an owned value | Its ownership is what the transitions move around. |
| Mailbox | **Primitive**: a queue of events per actor | Order and asynchrony live here. |
| Budget | **Primitive**: a number per turn | Fairness cannot be derived from anything else. |
| Exit reason | **Primitive**: `Exit` | A value, so that ending can be observed. |
| Monitor | Merged into **edge** | An edge says "tell `watcher` when `target` ends". |
| Actor | Derived | A `Pid`, a process, a mailbox and a status. There is no fifth thing. |
| Scheduler | Derived | A rule, not an entity: the head of a queue of runnable actors has the next turn. |
| Supervisor | Derived | An actor with ownership edges and a pure decision function. The core has no notion of it. |
| Capability | Derived, twice | At run time, holding a `Pid` is the ability to send. At compile time, `needs` rows say what code may touch. Neither needs a mechanism in the core. |

An **edge** is the one addition: `(watcher, target, owns)`. With `owns` false it is a monitor. With `owns`
true the target also ends when the watcher does. Erlang builds this second effect from links and an
exit signal the parent sends. One directed edge with one bit covers what supervision needs, with fewer
states to check. It does not cover everything a link does, see *What is missing*.

The **host**, the program around the runtime, is actor 0. It is never scheduled but has a mailbox and
edges like any other. So there is one way to send, monitor and own, not two.

## State

```
Runtime   = { slots, run queue, message nodes, edges, processes, clock }
Slot      = { generation, status, mailbox, edges in, edges out }
Pid       = ( generation, slot )
Status    = Free | Retired | Idle | Queued | Running | Exiting | Host
Event     = Message(M) | Down { pid, monitor, exit }
Exit      = Normal | Raised { class, reason } | Exited(reason) | Fault { code }
          | Killed | OwnerExited | NoActor
Execution = Yielded | Waiting | Completed | Raised { class, reason } | Exited(reason) | Fault { code }
```

A `Pid` is *live* if its slot has its generation and the slot is `Idle`, `Queued`, `Running` or `Host`.
Every operation that takes a `Pid` first asks this, in one function (`slot_of`).

With `Config.ascending` generations are counted for all slots together, and the next one begins when a slot is
taken that is not above the last. So a later actor has a greater `Pid`, which programs written for the BEAM rely
on. After the last generation each slot goes on with its own ones, as without it.

`Execution` is what one turn reports and `Exit` is how a life ended. They differ because three ways to
end are not the program's own doing.

## Transitions

*Ownership* says who holds the payload before and after. *Event* is the trace entry.

### Spawn
- **Requires** fewer than `max_actors` alive; for an owned spawn, fewer than `max_monitors` edges.
- **Does** claims a slot, sets it `Queued` at the tail of the run queue, holds the process until the
  current turn ends. An owned spawn adds an edge `(caller, child, owns)`.
- **Ownership** the process moves from the caller into the runtime.
- **Refusal** the process comes back in `SpawnError.Refused`. Nothing has changed.
- **Event** `Spawn`. **Reclaims** nothing.

### Send
- **Requires** a live target with fewer than `mailbox_capacity` messages, and fewer than `max_messages`
  in the whole runtime.
- **Does** appends to the target's mailbox. If the target is `Idle`, also *Wake*.
- **Ownership** the message moves from the sender to the mailbox. No byte of what it owns is copied.
- **Refusal** the message comes back in `SendError`, which says why. It never disappears.
- **Event** `Send` or `Refuse`. **Reclaims** nothing.

### Receive
- **Requires** the caller is `Running`.
- **Does** unlinks the oldest event of its own mailbox.
- **Ownership** the event moves from the mailbox to the process.
- **Refusal** an empty mailbox answers `None`. The engine then reports `Waiting`.
- **Event** `Receive`. **Reclaims** the queue node, into the pool.

### Schedule
- **Requires** the run queue is not empty and nothing is `Running`.
- **Does** takes the head off the queue, sets it `Running`, sets the budget to `config.budget`, and
  calls the engine once. Max precedes high. Preferred actors alternate with the highest ready class.
  A system request may lend priority for signal handling alone ([scheduler](scheduler.md)).
- **Ownership** the engine borrows the process, the context and itself for one turn.
- **Event** `Schedule`.

### Yield
- **Requires** the turn reported `Yielded`, or `Waiting` with a mailbox that is not empty.
- **Does** `Running` to `Queued`, at the tail.
- **Event** `Yield`, with the reductions spent.

### Suspend
- **Requires** the turn reported `Waiting` and the mailbox is empty.
- **Does** `Running` to `Idle`. The actor is in no queue. It costs memory and nothing else.
- **Event** `Suspend`, with the reductions spent.

### Wake
- **Requires** an event was just appended to the mailbox of an `Idle` actor.
- **Does** `Idle` to `Queued`, at the tail.
- **Event** `Wake`.

*Suspend* looks at the mailbox and *Wake* looks at the status, in one thread. So a message can neither
be slept through nor queue an actor twice.

### Exit
- **Requires** the turn reported an end, or `kill`, or the owner ended.
- **Does** the actor becomes `Exiting` at once and is no longer live. When the turn is over, every
  `Exiting` actor is reclaimed, in the order they ended:
  1. its outgoing edges are removed. Owned targets become `Exiting` with `OwnerExited`, newest first;
  2. its incoming edges are removed, and each watcher that is not itself `Exiting` gets one `Down`;
  3. `Engine.terminate` receives the process and can drain its closed mailbox and notify peers.
  4. the runtime hands each remaining message to `Message.reclaim`.
  5. its slot gets the next generation and becomes `Free`, or `Retired` after its last generation.
- **Ownership** everything the actor owned is disposed of. Nothing is inherited.
- **Refusal** none. Ending cannot fail.
- **Event** `Exit`, with the reason's hash, then `Down` for each watcher.

Ending is a worklist, not a recursion, so a chain of ten thousand owners does not use ten thousand
native stack frames.

### Monitor and Demonitor
- **Requires** fewer than `max_monitors` edges.
- **Does** adds an edge `(caller, target)` and answers a `MonitorRef`, a generational name like `Pid`. If
  the target is not live, the edge is removed again and `Down { NoActor }` is queued at once.
  `demonitor` removes an edge the caller itself holds. A `Down` already in its mailbox stays there.
- **Refusal** `OutOfMonitors`.
- **Event** `Monitor`, `Demonitor`.

### Restart
Not a transition of the core. It is *Exit* of the child, *Receive* of its `Down` by the supervisor,
`Supervisor.decide`, and *Spawn* of a new actor from the child's specification. The new actor has a new
`Pid` and a fresh state. Nothing passes from the failed one to it.

## Order

- Within a class actors run in arrival order except for preferred actors, passed turns and
  low actors, which rotate through the normal queue up to seven times when competing.
- A mailbox is first in, first out over all senders, which includes order per sender.
- Reclamation order within one turn is the order of ending; owned actors end after their owner is marked
  and before the next unrelated one.
- There is no other source of order. The clock is set by the host. So a run is a function of its inputs.

## What is missing, compared with Erlang

Known, and on the [roadmap](roadmap.md) because unmodified Erlang code needs them:

- **Links and exit signals.** Bidirectional, propagate a reason, can be trapped as messages. An owning
  edge does none of that.
- **Selective receive.** `receive` can skip messages and leave them queued. Here the engine would keep
  a save queue of its own. The mailbox needs no change for it.
- **Signal order.** On the BEAM exits, links, monitors and messages between two processes are all signals
  and keep their order relative to each other. Here `kill` takes effect at once and overtakes messages.
- **Timers, names, process dictionary, groups.** Not in the model at all.
