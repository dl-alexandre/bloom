# 18. Choose a priority class before a process

**Observation.** With one scheduler online, a max parent can start children in the order low,
normal, high, max. OTP runs them in reverse order. When low and normal each send a message
and yield repeatedly, normal sends 64 of the first 72 messages. The same choice must apply
after a wake or a change of priority.

**Decision.** Keep a FIFO for max and another for high. Share one queue between normal and low,
rotating a competing low actor to the tail up to seven times. Select the highest ready class
before considering a normal handoff. Leave the normal and preferred alternation in place.
Store the priority at creation and on a change, so selection needs no knowledge of the engine.

**Consequence.** The original I9 bound still applies to default actors. An unconditional bound
across priorities would require serving normal while max is ready. That would contradict
the choice observed on OTP. A program that keeps a higher class runnable can starve a lower
one. No priority changes the budget of a turn or the order of messages from one sender.

The first_priority and local_priority regressions exercise creation and subsequent changes.
