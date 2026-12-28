# Runtime specification, 0.1

What a program that uses package `actor` can rely on. The reasons are in the other documents, the exact
signatures in `runtime/`. Words in capitals are requirements that tests or models cover; numbers like I4
refer to [invariants](invariants.md).

## Creating and driving

`Runtime.new(engine, config)` makes an empty runtime. It does nothing by itself.

- `run(reductions) -> Outcome` gives turns until every actor is suspended (`Idle`) or the reductions are
  spent (`Paused`). It MUST stop between turns only. It may overspend by less than one turn. Splitting a
  run MUST NOT change the order of execution (I13).
- `advance_clock(now)` sets logical time. Earlier values are ignored.
- `shutdown()` ends every actor, disposes of every message and answers the totals. A runtime that can hold
  `linear` values MUST be shut down: the compiler refuses to let one go out of scope.

The host is an actor without turns: `spawn`, `send`, `post`, `monitor`, `demonitor`, `kill` work between
turns, and `receive` takes the next event addressed to it.

## Actors

- `spawn(process)` answers a `Pid` that no other life ever had or will have (I3). The actor can be sent to at
  once and first runs in its turn.
- `spawn_owned(process)` also makes the actor end when the caller does.
- An actor ends when its engine says so, when it is killed, or when its owner ends. From that moment it
  MUST NOT run (I2) and cannot be addressed. After the current turn nothing it owned is left (I10).
- The runtime MUST NOT give an actor a turn while it has one (I1).

## Messages

- `send(pid, message)` moves the message, or gives it back with a reason: `NoActor`, `MailboxFull`,
  `OutOfMessages` (I5).
- `post` is `send` for a sender that has no use for the refused message: it is reclaimed.
- Between one sender and one receiver, messages MUST arrive in the order they were sent (I7). Between
  several senders, the order is that of the sends, since there is one thread.
- A message MUST be received once or reclaimed once, never both and never neither (I4, I6).
- `send` success means "in the mailbox". It does not mean received, and nothing reports whether it was.

## Turns

- Max precedes high. In their absence the normal queue alternates with the preferred queue (I9).
  Low shares normal and goes to the tail up to seven times when competing.
- `pass_turn(pid)` lets a runnable normal actor continue with the remaining budget if no higher priority waits.
- A turn ends when the engine returns, and an engine MUST return when `spend` answers false.
- An actor that waits on an empty mailbox uses nothing (I8).

## Endings

- `monitor(pid)` promises one `Down` (I11), with the reason, or at once with `NoActor`. `demonitor` cancels it
  unless it has already been queued.
- `Down` ignores mailbox limits.
- `Down` arrives after every message the ended actor had sent to the watcher, because both go through the
  same queue in the order they happened.

## Supervision

`Supervisor` is a value an actor keeps in its state. It passes on its start and each `Down`.

- One for one: a child's end concerns that child only.
- `Permanent`, `Transient` and `Temporary` mean what they do in OTP.
- At most `max` restarts within `window` units of the clock, ends included. One more and the supervisor fails
  (I12), so its other children end and its own supervisor hears.
- Differences from OTP: a child that cannot be started makes the supervisor fail at once; there is no
  retry, no shutdown protocol with a timeout and no other strategy.

## Observation

- `counters()`: totals since the start. `sent = delivered + reclaimed + queued now` and `spawned = exited + alive
  now`, always.
- `trace()`: with `Digest`, one number over every transition; with `Record { limit }`, the entries too. Two runs
  with the same inputs MUST have equal traces (I13).
- `audit()`: checks the structure of every table against every other and lists what is wrong. For tests: it
  costs time proportional to the size of the runtime.

## Engines

An engine MUST pay with `spend` before each unit of work, MUST answer `Waiting` only when it has nothing to do
until an event arrives, and MUST keep a process it is given in a state it can continue from. It SHOULD
charge for work that depends on the size of data. `Fault` is for a defect it detected before harm was done.

## Not promised

- Real time. A turn is bounded in reductions, and a native step is as long as its author made it.
- Survival of a native trap ([failure model](failure_model.md)).
- Thread safety. A `Runtime` has one user at a time, which the borrow checker enforces.
