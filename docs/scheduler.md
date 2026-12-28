# Scheduler

## Rule

Each priority class has a queue. The selected actor has a turn of at most `budget` reductions. If it still has work
it goes to the tail. If it waits on an empty mailbox it leaves the queue until an event arrives.

```
Idle ──event──▶ Queued ──head──▶ Running ──Waiting, mailbox empty──▶ Idle
                  ▲                 │ │
                  └────Yielded──────┘ └──ended──▶ Exiting ──reclaimed──▶ Free
```

As in OTP, max comes before high and high before normal. Low shares the normal queue. Move a low
actor to the tail up to seven times per turn while others wait. Alone it runs immediately. Priority
applies on the first enqueue and changes take effect at the next enqueue. See ADR 18.

Driver work and system requests have their own scheduling rules. A port is an actor here (ADR [15](decisions/0015-ports-are-processes-with-drivers.md)), and on the BEAM it
is not. So whoever asked its port something went to the tail and waited for a turn of all others, eight times for one accepted
connection. With ten busy processes, 300 questions to a port let the others have 6,000 turns. On the BEAM it was 60. Listeners lost
connections because of that.

- **A normal turn can be passed on** (`Context.pass_turn`). When it ends, a normal actor goes on with what is left of it, if it has something to
  do. A process passes its turn to the port it asks, and the port passes it back with the answer. All of that is one turn, as long as any
  other, so nobody else waits longer. The 300 questions now cost the others 20 turns.
- **Ports get a share of turns** (`SERVICE`). A ready driver alternates with the highest runnable process class.
  When the only two entries are an older normal process and a driver, take the process first, including on a handoff.
  This keeps the driver reply from creating a second runnable entry. A new arrival goes behind the driver.
  A caller that keeps polling its own port at max priority cannot prevent the driver from running.
- **A system request can lend priority** (`Context.request`). The receiver handles its signals in mailbox
  order before it can execute user code. A turn that borrowed priority ends there. Only the receiver's
  own priority applies to the continuation. Ordinary messages, links and exit signals do not borrow.

## What it guarantees

- **No concurrent self-execution (I1).** One thread, and an actor is in the queue at most once. With several, see [below](#several-cores).
- **No budget while suspended (I8).** An `Idle` actor is in no queue. A million of them do not slow a turn.
- **Bounded waiting (I9).** With R normal actors runnable and no higher priorities, a runnable actor's next turn comes after at most R − 1
  others, and one of a preferred actor before each of them. Later arrivals of its own kind go behind it. Time is bounded only as far as a turn is.
- **Determinism (I13).** The order depends on the inputs alone. `Runtime.run(n)` stops only between turns,
  so cutting a run into pieces does not change it. A test compares trace digests for this.

## What it only assumes

A budget is cooperative. The engine calls `Context.spend` before each unit of work and stops when the
answer is false. What a unit is worth is up to the engine:

- **`Native`**: one step of a state machine. A step is Blood code and nothing can interrupt it. A step
  that loops for a second holds up everyone for a second. The compiler does not check this. Blood has no
  termination or cost analysis that could.
- **`guest.Vm`**: one instruction, plus one per 8 words copied or collected. Here the bound is real, since
  a guest has no way to run without spending. A single large copy may overdraw a turn. The excess
  is recorded in `Counters.reductions` but not carried into the next turn.

This is the same division as on the BEAM: compiled Erlang yields at function calls, a NIF that does not
return blocks its scheduler.

## The boundary

```
trait Engine<P, M, F> {
    fn execute(mut me: Self, mut process: P, mut cx: Context<P, M, F>) -> Execution<F>
    fn terminate(mut me: Self, move process: P)
}
```

A host can give each process its turn itself, with `Runtime.run_by`, and lend the engine something only for that long. That is how native
libraries get in without the engine being allowed to call them (ADR [14](decisions/0014-native-libraries.md)). `Runtime.outside` does the same between two
turns, for messages that no process sends.

The scheduler never looks at an event, an instruction or a state. An engine never touches the queue. Two
engines exist to keep that honest, and the scheduler has no line of code that differs between them.
See [execution engines](execution_engines.md).

## No native stack per actor

Between turns an actor is data. That is what makes a large number of them cheap and what makes killing
one safe at any point between turns: there is no stack to unwind.

It also shapes programs. A native actor cannot wait in the middle of a function: it returns `Receive` and
picks up from its state at the next event. Blood has no coroutines that could be stored and resumed
from safe code, so this cannot be hidden. The guest engine has no such limit, as its stack is part of the
process.

## Several cores

The CLI uses this loop with one scheduler until the first dirty call. Between turns,
[`runtime/handoff.blood`](../runtime/handoff.blood) moves each process into its own place, preserving
the generation of its address, the order of its messages and its position in the queue. With several
schedulers the CLI starts in this state, see [ADR 17](decisions/0017-several-schedulers.md). In either case [`runtime/crew.blood`](../runtime/crew.blood) takes the place of the queue and the mailboxes here. Everything
about turns, budgets and engines stays the same. What is different:

- **Three classes for both open and bound work.** Choose the highest eligible class across both sets.
  Merge the two heads by arrival order. A passed low entry rejoins at the tail. A low process competes with normal on either side. A scheduler taken offline
  still serves its own bound work. Only open work can move to another scheduler.
- **Idle schedulers take work from others.** Who wakes a process gets it into its own queue.
- **No determinism (I13).** The trace is off.
- **Bounded waiting (I9)** holds within a queue. A process may wait longer than others in a shorter one until somebody idle takes it.
- **Sleeping and waking are the host's.** The runtime records whom to wake. The [scheduler loop](../vm/cli/schedulers.blood)
  issues pending wake-ups before executing the selected process and again after the turn. A scheduler lists itself
  as sleeping before checking for work again. While others work, one sleeper checks at intervals of 1–8 ms.
  It can steal even a lone runnable process if its scheduler has finished no turn since the previous observation.
  Ordinary stealing takes up to half a queue rounded up, at most 32, leaving a lone process in place.
- **Any scheduler can tell a port it is ready.** Before a turn it can drain up to 16 port addresses and send `Wake`
  to each. The [Linux socket watcher](decisions/0015-ports-are-processes-with-drivers.md) uses `epoll`.
  A wake-up schedules work through the mailbox. Only the process running that port executes its callbacks.
