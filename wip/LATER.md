# Points set aside

Only what an Erlang program can reach blocks a landing. Everything here waits for its milestone.
Work that is called "in work" below was stopped on Dec 28, 2026. See [TABLED.md](../TABLED.md) for where it stands.

| Point | Reachable by an Erlang program | Milestone |
|---|---|---|
| Host ends a process that waits for the other schedulers (`Runtime.kill`): hangs 10 of 10 at 2 and 8 schedulers. runtime/crew.blood:919-933. Points B5 to B7 of the reading. | no, only a host that embeds the runtime | M4, after the landing |
| Limited mailboxes: control messages lost or a caller left waiting. Points B1 to B4, B11, and A1, A2 of the scheduler review. | no, only a host that sets such limits | M6 |
| A `send` trace is written before it is known that the message is sent, on a node without a name. vm/natives_process.blood:468, vm/exec.blood:559. | yes, with tracing | M6, with tracing |
| Exit with a native call running at one scheduler prints `returned` before `on_halt`. Older trees do it too. | yes, output order at exit | M4, before the landing: decide by the last correction round |
| Exact order of shutdown across ports, `later` at exit, the extra poll in the driver watch test | order only, stock varies too | M4 list |
| A resource costs about 1.4 µs more after the scheduler corrections (1,337 to 2,713 ns at one scheduler) | cost only | M5 |
| Key order of maps with 33 and 34 atom keys, warning timestamps, padding of hardware addresses, SCTP and MPTCP option tables | yes, no program may rely on it | M7 or never |
| Option `netns` of `inet` sockets answers `einval` | yes, needs root | M7 |
| Order in which accept timeouts expire is no longer compared. A row that hangs on both sides counts as equal | test only | M6 |
| 1 GB one way through a socket at 1.7 times, limit 1.5. Call into a native library at 2.73 times, limit 2 | cost only | M2 measures, M5 corrects |
| Memory kept after refused loads. LiveView memory about 5 MiB more after held channels, flat afterwards | cost only | M7 |
| Reduction counts of the Erlang-to-C translator, the translator itself, compiler comparison, free-on-exit, separate NIF library, compiler for Apple silicon | no | after M3, only if M5 asks for it |
| Four missed notifications in the db_connection suite, one late message in LiveView's reload test, one 20 ms timeout in oban. All pass alone | timing, cause not known | M2, repeated with the compiler on |
| Stop of 100 supervisor children one after the other takes longer than 500 ms under load | cost only | M5, in work since Dec 28 03:28 PST |
| Wording: 9 added lines of the M0 tree and the names BLOOM_JIT and BLOOM_SCHEDULERS say "Bloom", where the older rule wants `blood_actor` outside the README title | no | before 0.5, one text patch, or drop the rule |
| One scheduler: a driver or library callback that waits for another thread to call into the VM blocks, stock answers. `on_halt` comes after `returned` | yes, with native code that does this | M4, before 0.5 |
| ETS at one scheduler: `info` shows write_concurrency and decentralized_counters as asked for, stock switches them off (640 rows), 62 slot answers | yes | M4 list |
| A halt with a dump waits without a limit for a library that is being loaded, stock ends at once. Noted in vm/README.md | yes, only if a load never ends | M7 |
| First contact with an address in the few instructions before it closes. `finish` and `dlclose` of a driver run under the common lock. `try_unload` during a reload has no test | hardly | M7 |
| Mode check of the compiler sums up the whole heap at each entry. Programs with large heaps take hundreds of times longer (`ram` 4 h 45 min) | no, a test mode | M5 or M7: check only what an entry may touch |
| Encoding a JSON list of 300,000 elements about twice as slow as stock (171 to 308 ms against 65 to 177). Stop of one supervisor child 159,184 instructions against 74,834. Eight Phoenix tests and one of thousand_island miss their time limits by it | cost only | M5, measured again Dec 28: 1.79 and 2.72 times stock, next step is the cost of calling a built-in |
| bandit: one unexpected GOAWAY (line 1716), one missing error message (line 335). phoenix_live_view: a 1,000 ms and a 100 ms limit missed. finch line 355: 500 ms missed. All pass 20 of 20 alone | timing, cause not known | M2, repeated with the compiler and several schedulers |
| A new writer under automatic collection has 360 bytes in reserve where stock has 514, equal after growth | hardly | M7 |
| ETS lookup 1,857 instructions against 534. Left out of the present speed work, because the scheduler tree changes vm/tables | cost only | M5, after M4, measured again Dec 28: 1.79 and 2.72 times stock, next step is the cost of calling a built-in |
| sockets:file_between_data differed once on the tree with node connections, 60 runs alone and nine full ones agree. The comparison does not keep the first answer. | not known | M6: let the comparison keep both answers |
| bare_sockets round 144: a leftover select arrives before the final drain, 3 of 40 against 0 of 40 on stock | order only | M7 |
| Limit of a process heap (max_heap_size): decoding 3,000 JSON elements ends the process on stock at 16,000 words, not on Bloom. Heap words are counted differently | yes, a program with such a limit | M7 |
| Bulk data between nodes: 64 messages of 128 KiB take 61.0 ms against 10.5, one of 17 MiB 414 against 95 ms. Shared host | yes, time and memory: stock's own cases with 32 and 320 MiB end at a time or memory limit | M6, in work |
| Six timeouts of node tests in the thread sanitizer build, no report of the sanitizer | not known | M6, before it lands |
| Horde line 764 (200 tasks in one second) and two delta_crdt properties (60 s) miss their limits | cost only | M5, in work since Dec 28 03:28 PST |
| Process IDs rise with several schedulers only until the generation limit, then they may fall. No live PID is used twice | in theory, after about four billion generations | documented with M4 |
| Order of the arguments of + in the stack trace of badarith differs from stock in some cases (older than the speed patches) | yes, in error reports | M5, in work |
| After a close by the peer the notice arrives after 87 to 112 µs, stock 46 to 48 µs | time only | M7 |
| binary:referenced_byte_size of tails with single bits, term_to_iovec, iolist_to_iovec, bitstring_to_list and list_to_bitstring: 29 of 216 sizes differ | yes, only through that size | M7 |
| widths scan over all code points in check mode takes longer than 1,650 s, in batches of 1,024 it agrees with stock | no, check mode only | M7 |
| A child process that a worker starts ends later than on stock at eight schedulers. Seen only by a tracer that reads without waiting for the child (stock 0 of 200, ours 10 to 30 of 200). | order only, no program may rely on it | M5, with the scheduler work |
| Programs with windows (wx) start in 1.8 s on macOS, stock 0.2 s. In the background mode of macOS 31 s. Each atom a foreign thread makes is one question with a wait. An experimental patch gives 0.6 and 1.9 s, idle cost under 0.22 ms in 10 s | cost only | M5: finish the patch, look at Linux too |
| erlang:error/2 called through a fun in tail position leaves one frame too many in the trace (vm/exec.blood 92 to 96, vm/trace.blood 80 to 85). Old, on all trees | reachable, trace text only | M6, with the tracing set |
| iolist_size, iolist_to_binary and similar walks do not give their turn away. A shared list with 2^26 leaves holds a 20 ms timer for 1 s at one scheduler (3 s before the speed set) | reachable, delay only | M7, with the other long built-ins |
| **ordered_set, select with several fixed keys in the match specification**: rows come in the order of the clauses, not of the keys, in both directions, and the continuation fails with badarg on its first use. Old. Test: ordered.erl of review 5 | **yes, wrong answer** | **M5, in work since Dec 28 07:08 PST** |
| **Continuation of a select on a named set** follows the name, not the table. After rename and a new table of the same name it returns the new table's rows, after delete too, where stock gives badarg (vm/table_walks.blood 617 to 642). Old. Test: reuse.erl | **yes, wrong answer** | M6, first free seat |
| Receives with ever shorter timeouts leave their old alarms until they expire (15.9 MiB after 400,000 rounds, stock 0). Old. Test: alarms.erl | yes, memory for a time | M6, same set |
| persistent_term: replaced and erased values stay in memory (64 MiB after 32 changes of 1 MiB, stock 7). Old. Test: persist.erl | yes, memory | M6, same set |
| Native tracer modules (erl_tracer with enabled/3 and trace/5 in a NIF), 41 suite cases. Needs nested native frames in the host | yes, only programs that bring their own native tracer | M7, own job |
| Start with 16 schedulers fails when the address space is limited to 4 GiB or data to 2 GiB (vm/cli/schedulers.blood 43). Stock starts | yes, only with such limits (ulimit), not with container memory limits | M7: reserve less, or say why. **In work since Dec 28 04:15 PST.** Fails at 8 GiB too, with two schedulers |
| Tracing, open: message of a dirty native function takes over 500 ms, abort of a large meta trace stack inside Common Test, dirty thread assertion with one scheduler | yes | M6 line, in work |
| When the project moves to a compiler with blood PR 1795: experiments/match_move_result/refused.blood would be accepted, the experiment then fails | no, experiment only | with that compiler |
| Handing a socket to another process while its new owner already closes it: badarg instead of an error value, in 72 of 600 tries of a probe (stock 0). Each step of the handover asks the port separately | yes, only if a program closes a socket before the handover is done | M6 or M7, with calls into ports without a switch |
| Match specifications nested deeper than 512 are refused above 512, stock accepts 4,256 | yes, only for such depths | M7 |
| Two damaged code modules (copies 279 and 313 of the loader test) give changing results with several CPUs, on all trees | no, damaged files only | M7 |
| **With one scheduler process priorities have no effect** (all four served in order of arrival, stock: max, high, normal, low), and bound processes ignore priorities with several schedulers too (vm/cli/schedulers.blood 55, runtime/crew.blood 230 to 237). Old. Test: fair.erl | yes | **corrected**, lands with the second M5 set |
| **With one scheduler both kinds of dirty native calls run on the ordinary scheduler** and stop every other process while they run (vm/libraries.blood 413 to 420). Stock has its dirty threads there too. Old. Test: handoff.erl, handoff.c | yes, for example slow password hashing | **in work since Dec 28 04:15 PST** (moved up from M7), own design. Using the runtime for several schedulers instead costs 10 to 24 percent |
| Calls that are not tail calls cost one reduction, on stock about two, so such turns are up to 3.4 times longer than stock's (0.03 against 0.01 ms). Old. Test: calls.erl | only as a number in process_info(reductions) | documented, no change: more switches than gain |
| Ordering two lists with a long equal beginning needs 3.6 times stock's instructions per turn (turn 11.7 against 6.3 ms), matching binaries 2.4 times. Old. Test: turns.erl | yes, speed only | M5 after the gate, or M7 |
| **At one scheduler ets:info(T, decentralized_counters) and ets:slot on an empty ordered table answer as stock does with four schedulers** (false and the end marker on stock at one, true and badarg at four). Old, found Dec 28 | yes, only by asking for it | M6 corrections or M7 |
| **Literals of purged module versions are never given back** when each version differs (256 KiB per version in churn.erl, stock flat), and a process that keeps literals of several versions is not charged for all of them. Together with persistent terms that are replaced. Old, documented, found again by the M6 review | yes: code that is generated or reloaded again and again, persistent terms that change | **own job, in work since Dec 28 03:57 PST**, before 1.0. |
| Bound processes run on while their scheduler is offline or blocked, stock lets them wait. Test: affinity.erl | yes, documented (ADR 17) | M7 |
| The pipe for child signals can be full and lose a record (read from the source, programs.c, signals.c 30 to 67). The status of a port does not depend on it | not shown | M7 |
| Locks of tables have no first-come order. Every worker made progress in all tests | not shown | M7, only if starvation is ever seen |
| erlang:system_flag(multi_scheduling, block) answers disabled instead of blocked, bound work goes on. Test: sched.erl block/0 of the second review | yes | M7, with the offline schedulers above |
| A single long built-in on a list or term can't be divided, so a neighbour gets 7 turns where stock gives 34 (400 reversals). Before the set it was 0 | delay only | M7, with the other long built-ins |
| With compiled code off two iterator programs over maps cost 3.4 % more since the second speed set (receive dispatch and charging of collections). With compiled code 28 to 74 % less | cost only | M5 after the gate |
| Short TCP exchanges use 1.6 to 2.4 times the CPU of stock (2,000 exchanges: 234 against 98 ms at four schedulers, 137 against 84 ms at one). Older than the short wait before sleep, which lowers it at four | cost only | receive patch goes into the third set, rest see below |
| Calling something that is no function, not in tail position: stock shows the calling frame twice, Bloom once. Program: check_join.erl bad/0 | yes, trace text only | M6, with the tracing set |
| process_info(Pid, binary) lists binaries from 256 bytes on, stock from 65 (smaller ones stay in the process heap here). Order not promised | yes, tools for finding leaks | patch accepted, third set. Rest documented in vm/README.md |
| Wrong values of +sbwt, +sbwtdcpu, +sbwtdio and +swt: refused as on stock, texts and exit status now equal. Only the general usage list after the message is missing | yes, text at start only | patch accepted, third set |
| With compiled code off formatting integers in base 16 costs 4.6 % more since the short wait before sleep. With compiled code 0.7 to 0.9 % | cost only | M5 after the gate, with the iterators |
| Short TCP exchanges still need 2.32 (one scheduler) and 2.61 (four) times stock's instructions after the receive patch. Largest parts per side: driver callback 10,500 instructions, interpreted prim_inet and gen_tcp 10,800, port turn and reply 7,700, of about 60,000 | cost only | M5 after the gate, second round of the TCP worker |
| The first dirty native call at one scheduler can delay a timer once by up to 7.6 ms (stock 1.0), median 0.85 against 0.50 ms | yes, once in the life of a VM | documented |
| At one scheduler a driver whose init waits for its own thread, and that thread asks the VM for an atom, hangs. Same before the handoff. Test: single-scheduler driver init and reload of the halt suite | yes, special driver | M7 |
| Tracing of ports: the event `closed` is missing, and calls on a TCP port count 14 reductions where stock counts 59 | yes, with port tracing, reductions seen by the program | M6, with the tracing set |
| Known costs of the fast table calls: programs with large rows in tables +1.04 %, JSON +0.6 to 1.2 %, calls of built-ins through a fun +3.1 %, a refused write to a protected table 12 to 15 % (83 % at eight schedulers without split tables) | cost only | M5 after the gate |
| Inserting into small tables costs 3.1 to 3.3 times stock's instructions | cost only | M5 after the gate |
| At one scheduler, after the first dirty native call: messages +31 to 34 %, spawn +14 %, small tables +9.5 % instructions, because the shared runtime stays on | cost only | M7, with cheaper messages between schedulers |
| Requests for files are served one after the other at one scheduler (stock has ten threads): a blocked open of a pipe stops the next file request | yes | M7 |
| **Process dictionary**: a flat list, each put, get and erase walks it. 20,000 keys: about 5 s for put, stock 10 ms | **yes, grows with the square** | **M5, in work since Dec 28 07:08 PST** |
| **ordered_set, match or select with the first part of the key bound** scans the whole table. 200 matches in 100,000 rows: 2,850 ms, stock 0.2 | **yes** | **M5, in work since Dec 28 07:08 PST** |
| process_info/2, group_leader/2 and other signals to a normal process while loops of higher priority fill all schedulers: no answer, stock at once | yes, under full load | M5 or M6, after the two above |
| persistent_term:put loses sharing inside a term (list shared 18 times: 4.2 MB, stock 352 bytes) | cost, can grow without bound for strongly shared terms | M6, with the literals work |
| bag and duplicate_bag: tab2list keeps insertion order over all keys, stock groups objects of one key | order only, not promised by OTP | documented difference |
| system_monitor long_gc: no report. system_flag(system_logger, Pid): reports still go to the logger. counters memory with write_concurrency 120 instead of 1184 | yes, tools | M6 |
| Trace flags running with timestamps: the time between in and out is always zero | yes, tools that measure run time by tracing | M6 |
| Positions in the run queue are compared without regard to a wrap after 2^64 entries | no, theoretical | M7 |
| List subtraction with 65 or more different elements of the form {tag, {binary, binary}}: all get the same hash and go through the ordered path. Bounded, about twice stock at most by the comparable case, not measured | cost only | next change of vm/natives.blood |
