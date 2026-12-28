# 15. A port is a process, and each has a driver

Accepted, December 2026. Follows from ADR [12](0012-one-scheduler-per-core.md) and ADR [14](0014-native-libraries.md).

**Context.** `erl_driver.h` is the older of OTP's two interfaces for C code: 110 functions, with a driver behind a port instead of a function
in a module. OTP still uses it for programs of the operating system, for sockets as `gen_tcp` opens them, for `ram_file` and for the trace files
of `runtime_tools`, and `wx` borrows two of its functions. A driver is called when something happens to its port: somebody sends to it, a timer goes off, a file
can be read, a thread has finished, a process has ended. It answers whenever it likes, also from its own threads.

Until stage 3 this VM had one kind of port, for programs. The engine started the program, waited until it ended, and everybody waited with it.

**Decision.**

1. **A port is a process that runs no Erlang code.** Links, monitors, names, exit signals and the order of signals came for free with
   that, and a port cannot do anything that a process could not (ADR 12). Whatever happens to a port is a job in its queue. So no two
   callbacks of one port ever overlap, which is what a driver may rely on.
2. **What Erlang knows of a port is in the engine, what the driver knows of it is in the half in C.** After each callback the engine is told what has
   changed. Nothing is kept twice but what senders have to see before they send: whether the port is busy and how much waits for it.
3. **A driver runs as a native function does**: on the second stack, with questions instead of calls into the engine. Nothing of ADR 14 had to
   change. A question may now also mean "do this later", because a driver can change its port from anywhere.
4. **What this VM brings itself is a driver, too**, made with the same header: programs of the operating system, files that are already open, and
   `ram_file`. There is no second way to be a port. The three are written anew. What they do was read from OTP's documentation and
   tried on OTP.
5. **Readiness is separate from running a port.** [The file watcher](../../vm/nif/files.c) uses `poll`, with `select` on macOS
   for terminals and other devices. On Linux a separate thread waits for sockets with `epoll`. It checks the file number and version
   under one of 64 locks, discards stale events and rearms one-shot interest as needed. It releases the lock before giving notice.
   Any scheduler can pass the wake-up to the port. The port still runs its callbacks in its own turns. This lets a loaded driver
   watch sockets. The built-in `tcp_inet` driver remains work for stage 0.4.
6. **A program has a thread that starts it and waits for its end.** So no program holds up the engine, and children that a library starts
   itself are left alone. OTP has a program of its own for this, `erl_child_setup`.
7. **On macOS everything runs on the second thread of the program.** Windows exist only on the first one there. OTP lends it to a driver that
   asks, with `erl_drv_steal_main_thread`, and so does this VM. It is the only C outside of `vm/nif`:
   [`first_thread.c`](../../vm/cli/first_thread.c).

## Several schedulers

[ADR 17](0017-several-schedulers.md) keeps the queue per port. A driver that opts into per-port locking may run callbacks on
different ports at once. It must protect shared state, including scratch buffers. The [comparison driver](../../compat/otp/driver.c)
now gives each read its own buffer. Other drivers hold the common lock through the port turn.

When [the engine](../../vm/nif/seat.c) detaches a batch of requests from native threads, the pending count includes them
until the last answer. Subtracting just that batch leaves newer requests visible. Otherwise a send after joining a thread
can overtake that thread's last sends. [The driver tests](../../compat/otp/drivers.erl) check numbered sends followed by a marker,
count promised replies in the control callback and match a child port's exit to its own data and reason.

## What was found on the way

- **Messages could overtake each other.** A thread of a library sends a message, the library notices that and sends another one. The first waited
  in the queue for other threads, the second went directly. It was seen only while the computer was busy. Now the queue is emptied before
  each question.
- **An applied function lost its arguments** if it had to wait for the host, as `apply(fun erlang:monotonic_time/1, [second])` does. The call was
  started over with what it had left in the registers. All tests until then called such functions directly.
- **"Nobody can go on" was wrong** if the last one to say something was a program behind a port.
- **Ending with open windows crashed now and then**, in 2 of 60 runs. `exit` cleans up after all libraries, on the thread of the engine, while the loop of the windows
  still ran on the first one. Now a program that has lent its first thread ends without that. 60 more runs had no crash.

- **A told condition was not heard**, about once in some thousand waits. A native function that waits for a condition on the engine's thread
  waits a millisecond at a time and answers other threads in between. Whoever was told just when the millisecond was over waited for ever. Now
  the wait ends after each of them, which a condition may do at any time, and the caller looks for itself.

## How it was checked

- [`driver.c`](../../compat/otp/driver.c) calls every function of the header: 108 of OTP 28 and two more of OTP 29.
  [`drivers.erl`](../../compat/otp/drivers.erl) opens ports with it and does random things to them, on OTP and here, with the same file. Then
  it loads, unloads and replaces the driver while others use it.
- [`programs.erl`](../../compat/otp/programs.erl) runs random programs of the operating system behind ports: with lines, packets, much data, both
  outputs, an exit status, or without a file of that name.
- [`layout.c`](../../compat/otp/layout.c) compares the sizes and offsets of the structures with those of OTP's header.
- **OTP's own tests** for drivers and ports, from its source: seven suites, on the BEAM and here. They are not part of the check, since
  they need that source.
- Sixteen mistakes were put into the code, one at a time ([`scripts/mutate.py native`](../../scripts/mutate.py)). The comparison with OTP has to
  notice each. Four were missed at first, and there are tests for them now.

## Alternatives considered

- *Ports as objects of their own, as in the BEAM.* It has a scheduler queue for them, with locks and rules for who may run a port at once. That
  is where its speed with many ports comes from, and much of its complexity. Whether it is needed here shows when there are several cores.
- *The engine starts programs and reads files itself.* It was so until stage 3, and each option of `open_port/2` was one more thing to
  get right twice.
- *Everything on the first thread, and `wx` left out.* One thread less. But then an installed OTP has an application that cannot start.

**Consequences.** `os:cmd/1`, `open_port/2`, `erl_tar`, `ram_file`, `dbg` with trace files and `wx` run on OTP's own code. A driver can bring down
everything, as on the BEAM. The sockets of `gen_tcp` and `gen_udp` are drivers inside of the BEAM, and since stage 0.4 also
[here](../../vm/nif/sockets.c), made with the same header as all others. What a driver can still tell apart is
in [the list of differences](../../vm/README.md#what-is-different-from-the-beam).
