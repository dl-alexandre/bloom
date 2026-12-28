# Distribution ownership

## Serializing operations

All schedulers use one `Common.dist`. The scheduler with `core.hold()`
performs the operation synchronously. With a single scheduler the lock
stays held. No per-scheduler copy or background forwarding service owns
a second peer table.

* The first sender reserves the peer under the lock before posting
  `auto_connect`. Concurrent senders find the same pending ID. Connection
  and unlink numbers come from `next_in_order`. Ordinary references and
  host requests use the VM's existing disjoint scheduler number ranges.
* A pending frame belongs to its ID. Activation publishes the controller,
  drains that ID in order, then posts nodeup, all before unlocking.
  A process controller can switch to the distribution data API. It takes
  earlier messages for its handle in order, then owns a queue of fragments
  in Common. The output notification is armed only while the queue is empty.
  Draining below the low watermark or dropping the connection wakes suspended
  senders. Disconnect drops all remaining fragments and their binary holds.
  Other controllers continue to receive sends in their signal queues. A process runs only one turn at a time, so migration
  cannot move a later operation ahead of that post. Only the live ID and
  its controller or designated input handler may submit a frame. Unlink acknowledgments match the
  incarnation, serial number and both endpoints. An incoming link cannot
  recreate a link awaiting acknowledgment. A local relink supersedes the
  old unlink. Each posted link EXIT has a generation in Common. Unlink
  cancels outstanding generations for that pair even after disconnect.
  Receipt consumes the generation. Target exit retires any left over.
* A registry lookup captures a PID including its generation. A named
  watch records that PID and the name. Rebinding the name cannot retarget
  it. Controller input installs edges before delivering a spawn reply.
  The caller roots tags in its own heap. Until the reply, demonitor with
  `info` reports false and leaves the prospective monitor alone.
* Exit retains the current VM's system-exit, table, driver, trace, name,
  local edge, close and mailbox cleanup sequence. Once `cx.close()`
  excludes a new transfer, the scheduler checks the published distribution
  bit again, even for a PID missing from the usual leaver mask. It cleans
  up handles, pending calls, edges and watches under Common. Losing the
  controller or kernel resolves requests, links and monitors before
  nodedown. The kernel's node identity resets last.
* A node query copies the local name and peer values in one critical
  section. It builds its list and optional maps from that copy after
  releasing the lock. Foreign PIDs, ports and references carry counted
  holds indexed by node name, independent of connection IDs. A known
  node without a connection has type `known` and ID `undefined`.
  A single atomic word publishes the local name and creation.

## Lock order

1. Existing code publication drops Common before requesting the pause,
   obtains Common after other schedulers stand still, releases it before
   resuming them, and publishes through the existing version protocol.
   Distribution never initiates a pause or writes to World.
2. Common precedes a table lock and any short registry, atom, blob or
   process-place lock. No distribution entry waits for Common with a
   table locked. The registry lock is released before checking liveness
   or sending. A mailbox enqueue releases the place before scheduling a
   wakeup. Exit releases the place lock inside close before checking
   shared ownership. Common is released at the native call, signal
   handling or turn boundary.
3. Host I/O never waits for a peer with Common held. The host takes the
   request vector under the lock and services it in order after unlocking.
   It reacquires Common to retire failed allocations. The host's native
   handle map needs no second lock.

## Memory and I/O

The pending queue owns exported fragments. Export adds one hold per
external chunk. Draining moves each fragment into a signal, adding zero
holds. Import transfers the holds to the receiving heap. Abort, refusal
and discarded signals release them once. Spawn results, DOWN and EXIT
reasons use the same signal and disposal paths. No guest heap pointer
lives in Common. The heap of the active process carries its scheduler's
view of the shared long-binary table. A linked spawn outliving its caller
holds a copy of the caller's reason until the reply or connection loss.
Explicit abandonment keeps the separate `abandoned` reason.

Plain TCP uses OTP gen_tcp and tcp_inet. The listener moves to the
acceptor and accepted sockets move through setup to the controller.
Only the controller enables active-once reads. A linked writer also
monitors normal controller exit. TLS uses nonblocking loopback sockets.
The logical process owner can transfer an opaque number while the CLI
host retains every descriptor, context and session. Close removes the
entry before freeing it. A late answer must match both the recipient PID
and its outstanding request. Both CLI entry points close
remaining handles on return and on a host I/O error.

## Forced transitions

The test kernel in `smp.erl` holds handshake and input messages until the
desired transition. Each move binds the next turn, yields, and verifies
the actual scheduler ID. With one scheduler it yields on scheduler one.
The actor tests supplement the stock comparisons, which cannot call
Bloom's private carrier operations.

1. Two first senders race setup. Abort it, reconnect, reject the old
   handle and check all 16 fresh frames for per-sender order.
2. Transfer a registered listener, kill each owner, reject a dead
   recipient, interrupt an actual TLS handshake before handoff and kill
   a controller after activation. Check EPMD and socket counts before
   process shutdown. The audited build counts allocations and closes.
3. Hold an unlink acknowledgment across relink and replacement. Inject
   old exits and acknowledgments before checking the new link.
4. Replace a named target, race an alias reply, flush and controller
   loss, and check the original monitor and no duplicate DOWN.
5. Move the caller while requests wait. Collect its heap, abandon a
   request, kill a caller, inject a child exit and drop a connection.
   Verify tags, reply order, edge cleanup and pending demonitor semantics.
6. Kill the kernel during large sends and snapshot reads. Check the loss
   signals in order before nodedown and the final node identity. Blood
   tests check exact holds across collection, delivery and disposal.
