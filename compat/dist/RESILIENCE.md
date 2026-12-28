# Recovery probes

Run [resilience.py](resilience.py) as described in the [comparison guide](README.md).
Each case has a fresh stock reference and three substitutions. The server
and client have separate working directories. The runner checks the
listener belongs to the EPMD it started and verifies registrations before
and after replacing the peer. It stops or kills only its own children.

* `cycle` repeats disconnect, reconnection and relink three times.
* `restart` waits for deregistration, tries an absent peer, then checks a
  new incarnation and a stale PID.
* `pending` interrupts outstanding spawn requests with a peer loss.
* `deferred` stops the peer across relink, cancellation and abandonment,
  then resumes it to check late replies and monitor delivery.
* `inflight` replaces a peer with unacknowledged data in flight. Only
  fresh, acknowledged traffic has a delivery assertion.
* `writers` checks three concurrent senders across a disconnect. Each
  sends 40 messages of 64 KiB and a fence per connection.
* `owners` checks the writer, controller and socket on both peers. On
  Bloom it kills first a writer and then a controller. Stock disconnects
  through its native carrier.

The quiet window is 100 ms. A failure labelled `line N` refers to
[resilience.erl](resilience.erl). A successful reference has all the
expected ordered markers including `done`. Count markers from matching
substitutions separately from references and diagnostic reruns.
