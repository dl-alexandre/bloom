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
message. On the receiving turn, heap accounting replaces queued storage.
A stopped member releases its runtime and invalidates its routes. Work and
guest memory are checked between turns. One indivisible operation can overshoot
a turn, as in I9. These are logical VM limits, without OS containment guarantees.

Exercise the boundary in `vm/isolate_tests.blood` (I3–I10). Run ordinary VM
tests and stock OTP comparisons with the JIT off to check the default path.
