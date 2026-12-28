#!/usr/bin/env python3
"""Breaks the runtime and its engines one line at a time and reports what notices.

A suite that passes shows little until it has been seen to fail. Each entry is one plausible mistake.
The last column says who caught it: the compiler (the program is refused) or a test. Works on a copy.
"""
import os, queue, re, shutil, signal, subprocess, sys, tempfile, threading
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# package, file, text (must occur once), replacement, what mistake it is
MUTANTS = [
    ("runtime", "context.blood", "cx.slots[i] = slot_new(gen + 1, .Free)", "cx.slots[i] = slot_new(gen, .Free)", "a slot is reused under its old address"),
    ("runtime", "context.blood", "if gen >= cx.config.max_generation {", "if false {", "a slot is never retired"),
    ("runtime", "context.blood", "if slot <= cx.last_slot {", "if slot < cx.last_slot {", "the slot used last is used again under its old address"),
    ("runtime", "context.blood", "if slot <= cx.last_slot {", "if slot <= 1 {", "a slot below the last one gets a smaller address"),
    ("runtime", "context.blood", "if cx.last_gen >= cx.config.max_generation {", "if cx.last_gen > cx.config.max_generation {", "generations that all slots have in common go on without end"),
    ("runtime", "context.blood", "        .Free | .Retired | .Exiting => NIL\n", "        .Exiting => i.to_u32()\n        .Free | .Retired => NIL\n", "an ending actor is still addressable"),
    ("runtime", "context.blood", "    if cx.slots[i].status is .Idle {\n        trace_add(mut cx.trace, .Wake", "    if !(cx.slots[i].status is .Running) {\n        trace_add(mut cx.trace, .Wake", "a wake-up queues an actor that is already queued"),
    ("runtime", "context.blood", "    if cx.slots[i].status is .Idle {\n        trace_add(mut cx.trace, .Wake", "    if false {\n        trace_add(mut cx.trace, .Wake", "a message does not wake its receiver"),
    ("runtime", "context.blood", "if tail == NIL { cx.slots[i].head = node } else { cx.nodes[tail.to_u64()].next = node }\n    cx.slots[i].tail = node", "cx.nodes[node.to_u64()].next = cx.slots[i].head\n    cx.slots[i].head = node\n    if tail == NIL { cx.slots[i].tail = node }", "a mailbox is last in, first out"),
    ("runtime", "context.blood", "        refuse(mut cx, to)\n        return .Err(.MailboxFull(move message))", "        refuse(mut cx, to)\n        return .Ok(())", "a full mailbox drops the message and says it was sent"),
    ("runtime", "context.blood", "            .Some(lost) => event_reclaim(move lost)\n", "            .Some(_) => {}\n", "an overwritten message is forgotten"),
    ("runtime", "context.blood", "    if cx.slots[i].status is .Queued { run_unlink(mut cx, slot) }\n", "", "a killed actor stays in the run queue"),
    ("runtime", "context.blood", "    if cx.left < n || cx.slots[cx.current.to_u64()].status is .Exiting { return false }", "    if cx.slots[cx.current.to_u64()].status is .Exiting { return false }\n    if cx.left < n { return true }", "the budget does not end a turn"),
    ("runtime", "context.blood", "    if cx.left < n || cx.slots[cx.current.to_u64()].status is .Exiting { return false }", "    if cx.left < n { return false }", "an actor that killed itself runs on"),
    ("runtime", "context.blood", "if !e.live || e.owns || e.gen.to_u64() != monitor.word >> 32 ||", "if !e.live || e.owns ||", "an old monitor reference cancels a newer monitor"),
    ("runtime", "context.blood", "            cx.given = cx.left\n            run_unlink(mut cx, to)", "            cx.given = cx.config.budget\n            cx.left = cx.given\n            run_unlink(mut cx, to)", "whoever a turn is passed to has a whole one"),
    ("runtime", "context.blood", "    if cx.spend(1) { cx.passed = to }", "    cx.passed = to", "passing a turn on costs nothing"),
    ("runtime", "context.blood", "(slot == NIL || !cx.first_had)", "true", "the others wait for ever while preferred actors have something to do"),
    ("runtime", "context.blood", "    if cx.runnable == 0 { return NIL }\n", "", "a run in which nothing happens changes who is next"),
    ("runtime", "context.blood", "    if waits { run_unlink(mut cx, slot) }\n", "", "an actor is preferred while it stands in the queue of the others"),
    ("runtime", "runtime.blood", "        edge_remove(mut rt.cx, edge)\n        if !(rt.cx.slots[e.watcher.to_u64()].status is .Exiting) { down_send(mut rt.cx, e.watcher, pid, monitor, exit.clone()) }", "        edge_remove(mut rt.cx, edge)\n        down_send(mut rt.cx, e.watcher, pid, monitor, exit.clone())", "an actor that is ending is told of another's end"),
    ("runtime", "runtime.blood", "        if event_reclaim(move event) { rt.cx.counters.reclaimed += 1 }\n    }\n    slot_release", "        let _ = move event\n    }\n    slot_release", "a dead actor's messages are dropped, not reclaimed"),
    ("runtime", "runtime.blood", "    Engine.terminate(mut rt.engine, move process, mut rt.cx)\n", "", "a dead actor's state is dropped, not disposed of"),
    ("runtime", "runtime.blood", "        rt.cx.slots[moved.to_u64()].at = at.to_u32()\n", "", "moving a process does not update its position"),
    ("runtime", "runtime.blood", "if e.owns && !(rt.cx.slots[e.target.to_u64()].status is .Exiting) { doom(mut rt.cx, e.target, .OwnerExited) }", "", "owned actors outlive their owner"),
    ("runtime", "runtime.blood", "            .Waiting => if rt.cx.slots[i].head != NIL { requeue(mut rt.cx, slot, used) } else {", "            .Waiting => if false {} else {", "a message that came in during the last turn is slept through"),
    ("runtime", "machine.blood", "        while cx.spend(1) {\n            let input", "        loop {\n            let input", "a native actor ignores its budget"),
    ("runtime", "supervisor.blood", "now - t > s.intensity.window", "now - t >= s.intensity.window", "the restart window is one moment short"),
    ("runtime", "supervisor.blood", "s.recent.len() >= s.intensity.max.to_u64()", "s.recent.len() > s.intensity.max.to_u64()", "a supervisor allows one restart too many"),
    ("runtime", "supervisor.blood", "        .Transient => failed\n", "        .Transient => true\n", "a transient child is restarted after a normal end"),
    ("runtime", "supervisor.blood", "move cx.spawn_owned(", "move cx.spawn(", "a supervisor does not own its children"),
    ("guest", "vm.blood", "    p.stack.truncate(h.stack)\n", "", "a handler does not restore the stack"),
    ("guest", "vm.blood", "for t in p.stack { roots.push(t) }", "for _ in p.stack { roots.push(Term.nil()) }", "a collection forgets the stack"),
    ("guest", "vm.blood", "if tail { place_drop(mut vm.registry, p.at) } else", "if tail { } else", "a tail call leaks its old version"),
    ("guest", "vm.blood", "        for h in process.handlers { place_drop(mut me.registry, h.at) }\n", "", "ending a process forgets its handlers"),
    ("guest", "vm.blood", "is .Some(n) && n.1 != 0 {", "is .Some(n) {", "division by zero is not looked for"),
    ("guest", "vm.blood", "            p.at.ip -= 1\n", "", "a receive is not retried after waiting"),
    ("guest", "term.blood", "if first & 15 == TAG_MOVED { return", "if false { return", "a collection duplicates shared terms"),
    ("guest", "term.blood", "if w & 15 == TAG_HEADER && (w >> 4) & 15 == KIND_PID { scan += 1 + (w >> 8) } else {\n            if is_pointer(w) { h.words", "if false { } else {\n            if is_pointer(w) { h.words", "a collection reads an address as a term"),
    ("guest", "term.blood", "let base = h.words.len()", "let base: u64 = 0", "a received term keeps the sender's offsets"),
    ("guest", "code.blood", "            if v.users > 0 { return false }\n", "", "code is purged while a process runs it"),
    ("guest", "code.blood", "        g.versions[i.to_u64()].current = false\n", "", "loading leaves the old version current"),
    ("vm", "term.blood", "    move_terms(mut to, mut from, mut h.blobs, old, mut dictionary)\n", "", "the collector forgets the process dictionary"),
    ("vm", "term.blood", "    move_terms(mut to, mut from, mut h.blobs, old, mut inbox)\n", "", "the collector forgets messages that were not received yet"),
    ("vm", "term.blood", "    for i in to.held { h.blobs.hold(i) }\n", "", "a long binary that survives is not counted"),
    ("vm", "term.blood", "    for i in from.held[old.held..] { h.blobs.release(i) }\n", "", "a long binary that nothing leads to is kept"),
    ("vm", "term.blood", "    h.old = h.mark()\n    h.fresh = 0\n", "    h.fresh = 0\n", "what survived is not known to be old"),
    ("vm", "process.blood", "    if p.look < p.first + p.urgent { p.urgent -= 1 }\n", "", "an urgent message still counts after it was taken"),
    ("vm", "process.blood", "    p.look = std.num.min(p.look - 1, at)\n", "    p.look -= 1\n", "a receive that has gone further misses an urgent message"),
    ("vm", "process.blood", "    p.markers.clear()\n", "", "a marker passes over an urgent message"),
    ("vm", "signals.blood", "    l.clock = std.num.max(l.clock, version)\n", "", "a link that starts anew does not know how far the last one was"),
    ("vm", "signals.blood", "if version > l.all[i].version { if", "if true { if", "an older change of a link undoes a newer one"),
    ("vm", "signals.blood", "if l.all[i].version == version { let _ = try l.all.remove(i) }", "let _ = try l.all.remove(i)", "a link is forgotten because an older change was confirmed"),
    ("vm", "term.blood", "    if first & 15 == TAG_MOVED { return first >> 4 << 4 | pointer & 15 }\n", "", "the collector copies a shared term again each time it is reached"),
    ("vm", "compare.blood", "if x == y && (!exact || x.to_bits() == y.to_bits()) { YES }", "if x == y { YES }", "0.0 and -0.0 are taken for the same term"),
    ("vm", "compare.blood", "    if nested != DEEP { return nested == YES }\n", "    return nested == YES\n", "terms that are nested deep are never equal"),
    ("vm", "compare.blood", "if order == DEEP {\n                        if i < n { todo.push(Frame { a: f.a, b: f.b, exact: f.exact, at: i }) }", "if order == DEEP {", "the fields after one that is nested deep do not count"),
    ("vm", "map.blood", "                if order == SAME { i += 1 }\n", "", "merging two small maps keeps a key of both twice"),
    ("vm", "map.blood", "    if left == 0 { return hash_listed(h, first, start) }\n", "    if left == 0 { return start }\n", "what is nested deep in a key does not count for its hash"),
    ("vm", "map.blood", "if n - 1 > FLAT_MOST { return", "if true { return", "a map that has become small is still a tree"),
    ("vm", "map.blood", "            if n == 2 && shift != FIRST_SHIFT { return .Single(e) }\n", "", "removing a key leaves a node that leads to one key only"),
    ("vm", "map.blood", "        while at < n && crowd_before(world, core, here, h, h.field(node, at), key) { at += 2 }\n", "", "a later key with the same hash always goes first"),
    ("vm", "map.blood", "let (x, y) = if crowd_before(world, core, core.atoms.local_id(), h, a.entry.key, b.entry.key) { (a, b) } else { (b, a) }", "let (x, y) = (a, b)", "the first two keys with the same hash stay in insertion order"),
    ("vm", "map.blood", "{ if map_get(world, core, h, b, e.key) is .None { merged = map_put(world, core, mut h, merged, e.key, e.value) } }", "{ merged = map_put(world, core, mut h, merged, e.key, e.value) }", "merging a small map with a large one takes the values of the wrong one"),
    ("vm", "map.blood", "            for i in 1..(if kind == KIND_EXPORT { 2 } else { n + 1 }) { sum = mixed(sum + h.word(t, i)) }\n", "            for i in 1..n + 1 { sum = mixed(sum ^ t.word + h.word(t, i)) }\n", "the hash of a number depends on where it is"),
    ("vm", "phash.blood", "if n >= -0x800_0000 && n < 0x800_0000 {", "if n >= -0x800_0000 && n <= 0x800_0000 {", "the portable hash takes 2^27 for a small integer"),
    ("vm", "phash.blood", "                    others ^= hash\n", "                    others = blend(others, hash, 0)\n", "the portable hash of a map depends on the order of its keys"),
    ("vm", "phash.blood", "        if i < name.len() && v & 0xfe == 0xc2 && name.byte(i) & 0xc0 == 0x80 {", "        if false {", "the portable hash of an atom counts a character above 127 as two"),
    ("vm", "dates.blood", "== after) { low } else if", "== after) { before } else if", "an hour that exists twice is taken for summer time"),
    ("vm", "dates.blood", "(y % 100 != 0 || y % 400 == 0)", "y % 100 != 0", "2000 is no leap year"),
    ("vm", "number.blood", "            if z.to_i64() >> (b >> 4).to_i64() == x { .Some(z) } else { .None }\n", "            .Some(z)\n", "a shift of a small number drops bits"),
    ("vm", "number.blood", "            if fits(q) { .Some(q.to_u64() << 4) } else { .None }\n", "            .Some(q.to_u64() << 4)\n", "the smallest small number divided by -1 is itself"),
    ("vm", "number.blood", ".Right => if b < 60 << 4 {", ".Right => if b < 80 << 4 {", "a shift by more bits than a word has"),
    ("vm", "code.blood", "if (offset - c.offset).unsigned_abs() > 1_000_000 {", "if offset > c.offset {", "the time offset changes all the time"),
    ("vm", "natives_binary.blood", "std.bytes.load_u64_le(bytes, i) ^ c\n", "std.bytes.load_u64_le(bytes, i) ^ (c & 0xffff)\n", "CRC-32 forgets half of what was before"),
    ("vm", "expressions.blood", "    s.all[i] = .None\n    s.free.push(i)\n", "    s.free.push(i)\n", "a pattern that nothing leads to is kept"),
    ("vm", "expressions.blood", "    s.all[i] = .None\n    s.free.push(i)\n", "    s.all[i] = .None\n    s.free.push(i)\n    s.free.push(i)\n", "two patterns share a place"),
    ("vm", "random.blood", "    mix(mut x, c, d, b, 7)", "    mix(mut x, c, d, b, 8)", "a wrong rotation in ChaCha20"),
]

# What native libraries, drivers and programs need: no unit test reaches it, so a comparison with OTP judges these. That takes some
# minutes, and only `scripts/mutate.py native` does it.
NATIVE = [
    ("vm", "ports.blood", "                s.variables = []\n", "", "a second environment is added to the first"),
    ("vm", "drivers.blood", "        d.state.queued -= n\n", "", "what waits for a port only ever grows"),
    ("vm", "drivers.blood", "close_port(world, mut core, mut p, mut cx, atom(NORMAL), true, 0)\n            answer", "close_port(world, mut core, mut p, mut cx, atom(NORMAL), false, 0)\n            answer", "a closed port forgets what it has yet to write"),
    ("vm", "drivers.blood", "    port_left(mut core, state.driver)\n", "", "a driver keeps a port that has ended"),
    ("vm", "exec.blood", "core.x[1] = relisted(core, mut p.heap, n).word\n", "let _ = relisted(core, mut p.heap, n)\n", "an applied fun that has to wait loses its arguments"),
    ("vm", "exec.blood", "if how == .Fun || !f.own && (how == .Name || f.reason.is(UNDEF)) {", "if how == .Fun {", "a function that is gone is in a stack trace"),
    ("vm", "exec.blood", "if ms > 0 && world.has_gate {", "if false {", "a timeout starts at the last look at the clock"),
    ("vm/nif", "programs.c", "p->size = p->size << 8 | p->head[i]", "p->size |= (size_t)p->head[i] << 8 * i", "the length of a packet is read backwards"),
    ("vm/nif", "programs.c", "128 + WTERMSIG(status)", "WTERMSIG(status)", "a killed program looks as if it had ended by itself"),
    ("vm/nif", "programs.c", "if (p->busy != busy) set_busy_port", "if (p->busy < busy) set_busy_port", "a busy port stays busy"),
    ("vm/nif", "resources.c", "{ resource_of(at)->count++; }", "{ (void)at; }", "a resource that a library keeps is not counted"),
    ("vm/nif", "ram_file.c", "    if (!(f->mode & MAY_READ)) return say_error(f, EBADF);\n", "", "a file in memory can be read that is only for writing"),
    ("vm/nif", "driver_data.c", "(kind == ERL_DRV_MAP ? 2 : 1)", "1", "a map of a driver has half as many terms"),
    ("vm/nif", "driver_data.c", "driver_free_binary(d->of[d->first++]);", "d->first++;", "a piece of a queue is never let go"),
    ("vm/nif", "driver_data.c", "return !closing;", "return 1;", "a thread sends for a port that is closing"),
    ("vm/nif", "drivers.c", "    d->due = 0;\n    return 0;\n}\nEXPORT int driver_read_timer", "    return 0;\n}\nEXPORT int driver_read_timer", "a timer that was called off still goes off"),
    ("vm/nif", "files.c", "f->wait[w].door && f->wait[w].door != d) stolen", "false) stolen", "a port takes over a file and nobody is told"),
]

# How the engine does its work must not show. compat/inside/run.py judges these, in two minutes, and only `scripts/mutate.py inside` does it.
INSIDE = [
    ("vm", "exec.blood", "    if left == 0 { return pc }\n    left -= 1\n", "    if left == 0 { return pc }\n", "a call that is done with the instruction before it costs nothing"),
    ("vm", "exec.blood", "                cx.charge(had - left)\n                had = left\n", "                cx.charge(had - left)\n", "what was spent before a message to a name is paid twice"),
    ("vm", "exec.blood", "                // It may have added bytes to the heap.\n                allowed = words_allowed(world, p)\n", "", "the bytes of a new binary do not count until the next collection"),
    ("vm", "code.blood", "    if w & 15 == TAG_SMALL.to_u32() { .Some(w) } else { .None }", "    .Some(w)", "a comparison with an atom takes it for an integer"),
    ("vm", "exec.blood", "                    f = get(world, core, p, fun)\n                }\n                for k in 0..l.free.to_u64() { core.x[arity.to_u64() + k] = p.heap.field(f, k + 1).word }\n                p.cp = pc + 1\n", "                }\n                for k in 0..l.free.to_u64() { core.x[arity.to_u64() + k] = p.heap.field(f, k + 1).word }\n                p.cp = pc + 1\n", "a fun is called where it was before a collection"),
]

# Calls for which the engine stops in the middle of a turn and asks the system. compat/regressions/run.py judges these, in a minute, and
# only `scripts/mutate.py outside` does it.
OUTSIDE = [
    ("vm", "ports.blood", "    cx.pass_turn(pid_of(to))\n", "", "whoever asks a port waits for a turn of all others"),
    ("vm", "drivers.blood", "    signal(mut p.heap.blobs, mut cx, to, move packed)\n    cx.pass_turn(pid_of(to))\n", "    signal(mut p.heap.blobs, mut cx, to, move packed)\n", "whom a port has answered waits for a turn of all others"),
    ("vm", "libraries.blood", "        if !(vm.world.code[p.pc.to_u64()] is .Builtin { .. }) { cx.refund(1) }\n", "", "a call that asks the system is paid twice"),
    ("vm", "maths.blood", "    if x.is_none() && h.is_big(t) { let _ = core.fail(atom(BADARITH)) }\n", "", "an integer that is too large for a float is no number"),
    ("vm", "maths.blood", "return if p.heap.float_value(t).is_finite() { .Some(t) } else { core.fail(atom(BADARITH)) }", "return .Some(t)", "infinity is an answer"),
    ("vm/nif", "sockets.c", "(n == 1 && size > 0xff) || ", "", "a packet that is too long gets a head that is too small"),
    ("vm", "natives_process.blood", "SYSTEM, .None)?.as_count() == .Some(1)", "SYSTEM, .None)?.as_count()? == 1", "init cannot ask about processes that have ended"),
    ("vm", "load.blood", "    if at != l.base {\n", "    if false {\n", "a module gets a room that is too small for its tables"),
    ("vm", "load.blood", "        for i in l.led { l.out.constants[i.to_u64()] -= by }\n", "", "constants that are found again are looked for where they were"),
    ("vm", "rooms.blood", "    world.rooms[i].unit = NOBODY\n", "    if i + 1 < world.rooms.len() { return }\n    world.rooms[i].unit = NOBODY\n", "a room behind which there is another one is not used again"),
    ("vm", "versions.blood", "if vm.world.lambdas[i].unit == unit { vm.world", "if true { vm.world", "purging a version ends the funs of the same one that was loaded since"),
    ("vm", "table_walks.blood", "            w.over.reverse()\n", "", "what a limit leaves of a bag stays in its order"),
    ("vm/nif", "signals.c", "return came ? atomic_exchange(&came, 0) : 0;", "return came;", "a signal that has come is told again and again"),
    ("vm", "trace.blood", ".None => note_trace(mut p, f, std.num.max(1, core.depth))", ".None => note_trace(mut p, f, TRACE_DEPTH)", "a stack trace is always as long as usual"),
    ("vm", "boot.blood", "    install_for_code(mut vm)\n", "", "nobody says whether lines are counted"),
    ("vm", "drivers.blood", "if a != spared && a != vm.core.always { left += 1 }", "if a != spared { left += 1 }", "the end waits for the port that is always there"),
    ("vm/cli", "main.blood", "let directory = if std.sys.Fs.exists(\"$programs/preloaded/erl_init.beam\")? { \"$programs/preloaded\" } else {", "let directory = {", "a release looks for the first modules where they are only in an installation"),
]

# The drivers of sockets. compat/otp/compare.py judges these with the part `sockets`, in half a minute, and only `scripts/mutate.py sockets` does it.
SOCKETS = [
    ("vm/nif", "sockets.c", "    if (s->active == ONCE) s->active = PASSIVE;\n    else if (s->active == COUNTED", "    if (s->active == COUNTED", "a socket that is active once stays active"),
    ("vm/nif", "sockets.c", " && (in_headers || parts[0] != atoms[A_HTTP_ERROR]);", ";", "after a first line that is wrong come headers"),
    ("vm/nif", "sockets.c", "(in_headers || parts[0] != atoms[A_HTTP_ERROR])", "parts[0] != atoms[A_HTTP_ERROR]", "after a header that is wrong come no others"),
    ("vm/nif", "sockets.c", "        erl_drv_busy_msgq_limits(port, &low, &high);\n", "", "a connection does not have the limits of its listener"),
    ("vm/nif", "sockets.c", "    if (s->from && there) memmove(s->in, s->in + s->from, there);\n", "", "what has not been read is lost when room is made"),
    ("vm/nif", "sockets.c", "    if (s->told_owner) return;\n", "", "an owner hears twice that a connection has been closed"),
    ("vm/nif", "sockets.c", "        if (left <= s->low) release_sender(s, 0);\n", "        if (!left) release_sender(s, 0);\n", "a sender waits until everything is written"),
    ("vm/nif", "sockets.c", "        if (s->file >= 0 && !s->before_file) return send_file(s);\n", "", "what is sent during a file comes before it"),
    ("vm/nif", "sockets.c", "size_t pass = written < n ? 0 : written - n + skip;", "size_t pass = written < n ? 0 : written + skip;", "the head of a packet counts as part of it"),
    ("vm/nif", "sockets.c", "    if (s->first) return refuse(EALREADY, to);\n", "", "two can wait for the same bytes"),
    ("vm/nif", "sockets.c", "    if (code == HAS_CLOSED && s->state & IS_CONNECTED) s->tells_sender = true;\n", "", "the first to send after the end does not hear that it was closed"),
    ("vm/nif", "sockets.c", "        *at = r->next;\n        if (s->last == &r->next) s->last = at;\n", "        *at = r->next;\n", "the last who waits for a connection ends and the next is forgotten"),
    ("vm/nif", "sockets.c", "if (before && driver_sizeq(s->port) >= s->high)", "if (driver_sizeq(s->port) >= s->high)", "the first to leave something has to wait"),
    ("vm", "drivers.blood", "        d.state.writes = flags & (IS_CLOSING | HAS_ENDED) == IS_CLOSING\n", "", "one cannot ask about a port that still writes"),
    ("vm/nif", "sockets.c", "        if (how) s->knows = true;\n", "", "one who could not close their side hears of a reset"),
    ("vm/nif", "sockets.c", "        tell_owner(s, code);\n        return close_file(s);\n", "        return;\n", "a socket stays open after sending has failed"),
    ("vm/nif", "sockets.c", "    if (how != 0 && (driver_sizeq(s->port) || s->file >= 0)) {", "    if (how == 1 && (driver_sizeq(s->port) || s->file >= 0)) {", "both directions are closed before everything is written"),
    ("vm/nif", "sockets.c", "    if (s->shuts) {\n", "    if (false) {\n", "one can send behind the end"),
    ("vm/nif", "sockets.c", "if (s->shuts != 1) s->shuts = how;", "s->shuts = how;", "the last wish for what is to be closed counts"),
    ("vm/nif", "sockets.c", "    if (drops || !(s->selected & ERL_DRV_WRITE)) clear_output(s);", "    if (!(s->selected & ERL_DRV_WRITE)) clear_output(s);", "what is left is written although nobody wants to linger"),
    ("vm/nif", "sockets.c", "            if (s->active == PASSIVE && !(s->state & BUSY)) s->tells_sender = true;\n", "", "nobody who sends hears that something could not be written later"),
    ("vm/nif", "sockets.c", "            if (s->active == PASSIVE && !(s->state & BUSY)) s->tells_sender = true;\n", "            s->tells_sender = true;\n", "the next one hears of an error that the one before was told"),
]

# What is chosen when the system starts, by a few programs of compat/otp/boot.py.
STARTED = [
    ("vm/cli", "main.blood", "        while rooms < n { rooms *= 2 }\n", "", "there is room for 1,024 processes, whatever was asked for"),
    ("vm/cli", "main.blood", "        if !args[i].starts_with(flag) || (i > 0 && args[i - 1] == flag) { continue }\n", "        if !args[i].starts_with(flag) || last.is_some() { continue }\n", "the first of two wishes counts"),
    ("vm", "natives_process.blood", "    if is_full(world, mut core, mut p, mut cx) { return .Some(no_birth(mut core, mut p, how, SYSTEM_LIMIT)) }\n", "", "a request for one process too many is an error at once"),
    ("vm", "natives_process.blood", "    if core.processes < core.limits.processes { return false }\n", "    if core.processes <= core.limits.processes { return false }\n", "there is one process more than there may be"),
    ("vm", "process.blood", "    std.mem.swap(mut core.blobs, mut h.blobs)\n    process_end(mut core, move p)\n    std.mem.swap(mut core.blobs, mut h.blobs)\n", "    process_end(mut core, move p)\n", "what a port without room had is looked for elsewhere"),
    ("vm/nif", "sockets.c", "NO_MORE_PORTS)", "EINVAL)", "a connection without a port is a wrong argument"),
]

# The other half of `prim_socket`, the same way with the part `bare_sockets`.
BARE = [
    ("vm/nif", "socket_module.c", "return stay_first(env, s, READS, a[3]), unlock(", "return unlock(", "whoever has got a part loses its turn"),
    ("vm/nif", "socket_module.c", "    s->reads = 0;\n    if (s->reads_ahead", "    if (s->reads_ahead", "what others have read before counts as part of this"),
    ("vm/nif", "socket_module.c", "    s->lines[way] = w->next;\n    drop_waiter(env, s, w);\n    next_turn(env, s, way);\n}", "    s->lines[way] = w->next;\n    drop_waiter(env, s, w);\n}", "the next in line is not told that it is its turn"),
    ("vm/nif", "socket_module.c", "        if (!first || !is_me(env, &w->pid)) abort_waiter(env, s, w, why);\n", "", "those who wait do not hear that reading has failed"),
    ("vm/nif", "socket_module.c", "            if (!first || !told) abort_waiter", "            if (!first) abort_waiter", "the first who waits does not hear that the socket is closed"),
    ("vm/nif", "socket_module.c", "    if (polls) return *otherwise = name(env, \"timeout\"), false;\n", "", "whoever does not want to wait stands in line"),
    ("vm/nif", "socket_module.c", "    if (!first) return unlock(s, name(env, \"ok\"));\n", "", "the first in line is told again when another gives up"),
    ("vm/nif", "socket_module.c", "                *w = gone->next;\n                drop_waiter(env, s, gone);\n                if (first) {", "                *w = gone->next;\n                drop_waiter(env, s, gone);\n                if (false) {", "when the first in line ends the next is not told"),
    ("vm/nif", "socket_module.c", " while (!code && part && (!size || (size_t)n < size));", " while (false);", "a file is sent only once, however much there is"),
    ("vm/nif", "net_module.c", "if (!read_short(env, a[0], interface, sizeof interface)) return error(env, \"einval\");", "if (!read_short(env, a[0], interface, sizeof interface)) return badarg(env);", "a name that is too long is no answer but a failure"),
]


WORKERS = 4
# The system remembers a connection for half a minute, and has numbers for 16,384. With several comparisons of sockets at a time there are none left,
# and everything fails, whatever the mistake.
NETWORK = threading.Lock()


def named(only):
    others = {"native": NATIVE, "inside": INSIDE, "outside": OUTSIDE, "sockets": SOCKETS, "bare": BARE, "started": STARTED}
    return others.get(only) or [m for m in MUTANTS if only in m[4] or only == m[0]] or [m for m in NATIVE + INSIDE + OUTSIDE + SOCKETS + BARE + STARTED if only in m[4]]


def main():
    chosen = [m for only in sys.argv[1:] or [""] for m in named(only)]
    work = tempfile.mkdtemp(prefix="mutate-")
    copies = queue.Queue()
    try:
        for i in range(WORKERS):
            copy = os.path.join(work, str(i))
            shutil.copytree(ROOT, copy, symlinks=True, ignore=shutil.ignore_patterns(".git", ".toolchain", "out", "atomvm", "otp-emu", "*.blood-tmp-*"))
            os.symlink(os.path.realpath(os.path.join(ROOT, ".toolchain")), os.path.join(copy, ".toolchain"))
            copies.put(copy)
        with ThreadPoolExecutor(WORKERS) as pool:
            verdicts = []
            for mutant, (verdict, detail) in zip(chosen, pool.map(lambda m: attempt(copies, m), chosen)):
                print(f"{verdict:9}{mutant[0]:8} {mutant[4]}{detail}", flush=True)
                verdicts.append(verdict)
    finally:
        shutil.rmtree(work)
    print(", ".join(f"{verdicts.count(v)} {v}" for v in sorted(set(verdicts))))
    if "MISSED" in verdicts or "BROKEN" in verdicts:
        sys.exit(1)


def attempt(copies, mutant):
    package, name, old, new, _ = mutant
    copy = copies.get()
    path = os.path.join(copy, package, name)
    with open(path) as f:
        source = f.read()
    try:
        if source.count(old) != 1:
            return "BROKEN", f"  [its text occurs {source.count(old)} times]"
        with open(path, "w") as f:
            f.write(source.replace(old, new))
        if mutant in NATIVE: return judge_by(copy, "compat/otp/compare.py", "cases", "mistakes", "ram", "native", "drivers", "programs")
        if mutant in SOCKETS + BARE: return judge_by(copy, "compat/otp/compare.py", "sockets" if mutant in SOCKETS else "bare_sockets")
        if mutant in STARTED: return judge_by(copy, "compat/otp/boot.py", "limits", "limits_chosen", "limits_chosen_twice", "all_processes", "all_ports", "no_port_for_accepted")
        if mutant in OUTSIDE: return judge_by(copy, "compat/regressions/run.py")
        return judge_by(copy, "compat/inside/run.py") if mutant in INSIDE else judge(copy, package)
    finally:
        with open(path, "w") as f:
            f.write(source)
        copies.put(copy)


def judge_by(copy, script, *arguments):
    vm = os.path.join(copy, "vm-mutant")
    built = subprocess.run([copy + "/scripts/blood", "build", "vm.cli.main", "-o", vm], cwd=copy, capture_output=True, text=True)
    if built.returncode:
        return "compiler", ""
    if not {"sockets", "bare_sockets"} & set(arguments): return compared(copy, vm, script, *arguments)
    with NETWORK: return compared(copy, vm, script, *arguments)


def compared(copy, vm, script, *arguments):
    # A group of its own: an engine that waits for ever has to end with the script that started it.
    compare = subprocess.Popen([os.path.join(copy, script), *arguments], cwd=copy, env={**os.environ, "VM": vm, "FEWER": "10", "SHOW": "3"},
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, errors="replace", start_new_session=True)
    try:
        said, _ = compare.communicate(timeout=240)
        if "eaddrnotavail" in said: return "BROKEN", "  [no ports were left]"
    except subprocess.TimeoutExpired:
        return "test", "  [did not end]"
    finally:
        try: os.killpg(compare.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError): pass
        compare.wait()
    found = re.findall(r"^([\w:?]+): \d+$", said, re.M) or re.findall(r"^---- (\S+)$", said, re.M)
    return ("MISSED", "") if compare.returncode == 0 else ("test", "  [" + ", ".join(found[:4]) + "]")


def judge(copy, package):
    def blood(*args):
        # A test that hangs is stopped by the compiler, well before the compiler is stopped here. Otherwise it would go on alone.
        return subprocess.run([copy + "/scripts/blood", *args], cwd=copy, env={**os.environ, "BLOOD_TEST_TIMEOUT_MS": "30000"}, capture_output=True, text=True, timeout=60)
    try:
        check = blood("check")
        if check.returncode != 0:
            code = re.search(r"rejected (\w+)", check.stdout + check.stderr)
            return "compiler", f"  [{code[1] if code else '?'}]"
        test = blood("test", package)
    except subprocess.TimeoutExpired:
        return "test", "  [did not end]"
    return ("MISSED", "") if test.returncode == 0 else ("test", "")


main()
