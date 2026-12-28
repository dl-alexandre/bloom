# Free on exit experiment

The derived Linux and JIT build remains on the ordinary collector by default.
Set `BLOOM_FREE_ON_EXIT=1` at VM startup to opt in. The engine receives this
setting before it creates any process, including in the OTP boot path.

Every VM process already owns an offset-addressed Area (ADR 9). It allocates
by appending words and short bytes. No pointer into a second process survives
a send. Long binaries and resources are tracked separately by hold indices
(ADR 14). A new lexical Blood arena could not outlive a turn.

The experiment spends up to the ordinary default first-heap budget in that
first area, without the intermediate 512, 1024 and 2048 word growth steps.
The trigger is the smaller of 4096 and the configured first heap, in the same
units as Heap.used. This bounds the extra trigger allowance at 3584 words per
process. It is a deterministic measure of allocation lifetime. An idle process
can stay in its first area indefinitely. The allowance is lazy. No 32 KiB
reservation is made. No workload or host clock participates in the decision.

The trigger applies at existing safe points in the interpreter and JIT.
As in the control, one operation, an imported message or a turn receiving
signals can overshoot it. It is not a hard byte cap. Heap.used charges one
word per 128 bytes of fresh external binary data. The stack, reserved capacity
and external resources are separate. A configured maximum retains the ordinary
initial trigger and post-collection live-size check. A request for collection,
zero heap stress and hibernation still reach the existing collector. At the
first collection all original root sets take part. The collection count then
permanently selects ordinary generational behavior.

Exit first exports escaping terms, deals with ports, tables and pending signals,
and releases the held indices once. The uncollected process returns from
process_end before insertion into the spare pool. Blood drops the owned vectors
without tracing their terms. The control also has no exit collection. Neither
policy makes all teardown constant time. Resource holds, edges and messages
require individual cleanup. Dropping a vector does not guarantee an RSS decrease.

Set `BLOOM_REGION_STATS=1` to print cumulative counters at CLI shutdown. Started
counts process constructions, including unsuccessful admission. Bulk counts
exits without collection. Normal, abnormal and killed classify those with a
recorded reason. Bytes counts logical private words and short bytes dropped,
excluding spare capacity, stack and external storage. Holds counts references
released, not unique resources. Threshold and required classify first collections
by trigger (forced, below trigger, or limited in the latter case). Subsequent
counts every collection of a survivor. The counters are diagnostic and never
drive scheduling. See vm/region_tests.blood for the I4 and I10 checks.
