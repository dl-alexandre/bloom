# Roadmap

The goal is a full replacement for the BEAM and ERTS, the runtime under Erlang (ADR [11](decisions/0011-replace-the-runtime-of-erlang.md)).
The final test is a large production application, unmodified, that boots and passes its own test suite (ADR
[2](decisions/0002-final-acceptance-test.md)). The gaps, G1 to G12, are described in
[feasibility](blood_feasibility.md#the-gap-to-the-acceptance-test).

Every stage has the same kind of test: **run the same `.beam` files on Erlang/OTP and here, and compare.** And every stage ends at
[a gate](#the-gate) that measures speed against the BEAM with and without its JIT.

| Stage | What it adds | Closes | Finished when |
| --- | --- | --- | --- |
| **0.1** Runtime and engine boundary | Actors, scheduler, two engines | prepares G1, G2 | Done |
| **0.2** AtomVM parity | Sequential code, processes, timers, code loading | G1, most of G2 | **485 of 485** of AtomVM's own tests answer as on OTP (ADR [10](decisions/0010-atomvm-parity.md)). **Done** |
| **0.3** OTP itself, and native code | Booting OTP. The functions its libraries need. The C interfaces `erl_nif` and `erl_driver` | rest of G2, G3, G4, G5, G8 | [Four stages](#done-03-otp-itself-and-native-code), OTP's `crypto` and `asn1` loaded unmodified among them. **Done, with one limit of its gate missed** |
| **0.4** Elixir, sockets, the application | Elixir's compiler and tools running here, `gen_tcp`, `gen_udp` and TLS, and with them the application of ADR 2, as far as one core carries it | G6, G9, a part of G5 | [Four stages](#now-04-elixir-sockets-and-the-application) |
| **0.5** Several cores | One scheduler per core, processes that move between them, dirty schedulers | G11 | Every test so far passes on 1, 2 and all cores. Speed grows with the cores |
| **0.6** The test ladder | Other nodes, tracing, and whatever else its suites find missing | G3, G5, G10, G12 | [Four rungs](#the-test-ladder), the last of them the final test. Two nodes, one of them the BEAM, talk to each other |
| **0.7** Compiled code | A second tier that compiles hot modules ahead of time, from the types in their `.beam` files | G11 | The ladder passes again with it switched on. The gate shows what it brings |
| **1.0** | | | All rungs, on all cores, with both tiers |

Dates are not given: nothing here has been estimated. That a stage is much work is no reason to cut it (ADR 11). A failed gate is.

## The gate

The same programs on this VM, on the BEAM with its JIT and on the BEAM built without it. Single-process speed alone would flatter
or damn the wrong things: what Erlang is used for is many processes that talk.

| Measured | Why |
| --- | --- |
| Starting a process and seeing it end; 100,000 alive at once; memory of one | The unit of everything else |
| A message there and back between two processes; around a ring; many senders to one; 1 word, 100 words, 100 KB | The cost of isolation |
| `receive` with other messages in front; with a timeout that never fires | What `gen_server:call` does each time |
| The thirteen sequential programs of [stage 1](../vm/README.md#speed) | The interpreter alone |
| From 0.5 on: the same on 1, 2 and all cores | Whether the design scales |

Passed when all of it is measured and published, and nothing became more than 10% slower than at the gate before without a written
reason. What the ratios have to be is set for each gate before it is measured.

| Gate | To pass, as a geometric mean over the programs | |
| --- | --- | --- |
| 0.2 | Spawning and messages at most 2 times the time of the BEAM without JIT. Sequential code: at most 4 times | Confirmed, for this milestone only |
| 0.3 | No worse than 0.2, and [five limits](#the-gate-of-03) for what is new | Four of the five hold |
| 0.4 | No worse than 0.3, and [six limits](#the-gate-of-04) for what is new | Set before anything of it was measured |
| 0.5 | Messages and spawning on all cores: at least 0.7 of the BEAM's own gain from the same cores | Proposed |
| 0.6 | Sequential code at most 2 times the BEAM without JIT, and a call into a native library, too: the limit that 0.3 missed | Proposed |
| 0.7 | Hot modules, compiled: faster than on the BEAM with its JIT | The size of the lead is open |

**A full replacement has to beat the BEAM with its JIT.** The limits of 0.2 only say that an interpreter is good enough to go on from.
They are not what the project settles for, and no later gate may point to them.

## Now: 0.4, Elixir, sockets and the application

The final test comes early. It was meant for the end of the ladder, but nothing finds gaps as well as a large program that nobody here wrote.
What 0.4 cannot reach is the whole of it: that needs several cores and more speed, and stays the last rung of the ladder. In exchange,
other nodes moved from 0.4 to 0.6. The application runs on one node, and OTP's suites need two.

**One rule for all four stages: each gap that is found becomes three things**, a fix, the smallest case that shows it, and a comparison
of that case with OTP that runs in `vm/check.sh` from then on. A gap that stays is written down with its reason. No test is changed to pass.

1. **Elixir runs here.** `elixir`, `elixirc`, `mix` and `ex_unit` as they are installed, started by their own scripts. The bar:
   - Elixir's compiler, running here, compiles Elixir's own six applications. The `.beam` files are the same as those it writes on OTP.
   - Elixir's own test suites give the same list of results as on OTP, test by test.
   - The memory of a module goes back when it is purged. Compiling Elixir code makes and purges thousands, and until 0.3 each stayed.
2. **Sockets. Done.** What is behind `gen_tcp`, `gen_udp`, `inet` and `socket`, for IPv4, IPv6 and local sockets, waited for with `kqueue`. The bar:
   - 50,000 generated steps with sockets, right and wrong ones, answer as on OTP. **50,477 do, and 19,674 with the functions below `socket`.**
   - OTP's `ssl` and `inets` run unmodified: TLS 1.2 and 1.3 between this VM and the BEAM, in both directions. **They do, and DTLS.**
   - OTP's own suites for `gen_tcp`, `gen_udp` and `inet` give the same list of results as on OTP, but for tests that need a second node. **They do**, with
     OTP 28.5: of 251 tests 195 pass, 46 are skipped and 10 fail, the same ones on both ([`suites.py`](../compat/otp/suites.py)).
3. **The packages.** Phoenix, LiveView, Ecto with Postgrex, Oban, Bandit and what they stand on, with their native libraries. The bar:
   - `mix` compiles all packages the application uses here, to the same `.beam` files as on OTP.
   - The own test suites of ten of them, chosen by how much rests on them, give the same list of results as on OTP.
4. **The application**, unmodified, from an empty build directory:
   - It is compiled by the compilers running here, to the same `.beam` files as on OTP.
   - It boots. The same processes are in its supervision tree, and its endpoint answers with the same pages as on OTP.
   - Its own test suite runs. The list of results is compared with that of OTP on the same computer, test by test. Every test that passes there and
     not here has its reason written down. How many are left at the end is the result of this milestone, whatever the number is.

**Finished when** the first three hold, the fourth compiles, boots and has its list, and the gate is passed.

**Where it stands.** Stage 2 is done, on Linux on x86-64 as well as on macOS. Stage 1 works, measured on macOS: of the tests of Elixir's own
suites 456 of 456 of `ex_unit`, 278 of 278 of `iex`, 7,444 of 7,445 of `elixir` and 925 of 928 of `mix` have the same result as on OTP. The one
of `elixir` needs the native records of OTP 29, the three of `mix` depend on the order in which a table is walked. Stages 3 and 4 are under way.

**What comes after it, in this order:** a compiler from `.beam` code to x86-64, a first part of 0.7 that exists as a patch, then several cores
(0.5), then other nodes and OTP's own suites (0.6). The compiler moved to the front because the final test needs speed first.

### The gate of 0.4

One core on both sides: the BEAM runs with one scheduler.

| Measured | To pass | Result |
| --- | --- | --- |
| Processes, messages and sequential code, the 28 programs of 0.2 | At most 10% slower than in 0.3, each of the two means | Not measured yet |
| Compiling Elixir's own application `elixir` with Elixir | At most 2.5 times the BEAM without JIT | Not measured yet |
| The memory that takes at its highest point | At most 2 times the BEAM | Not measured yet |
| Making, calling and purging a module, 20,000 times | The last 1,000 take no more memory than the first 1,000 | They do not |
| 100 bytes there and back through `gen_tcp` on one computer, and 1 GB in one direction | At most 1.5 times the BEAM without JIT, each | There and back 1.2. One direction **1.7: missed so far** |
| A page of a Phoenix application over HTTP, without a database | At most 2 times the BEAM without JIT | Not measured yet |

**Would stop the project** if the memory that Elixir's compiler needs here did not fit where the BEAM's fits, or if one core turned out so slow that
the application cannot be compiled within a day.

## Done: 0.3, OTP itself and native code

An installed OTP, unmodified, with this VM in place of `beam.smp` (ADR [13](decisions/0013-otp-boots-unchanged.md)), and then the C
libraries that OTP and others load into it. Each stage has a count of its own, with OTP 28 and OTP 29:

1. **OTP boots. Done.** `init`, `kernel`, `stdlib` and `sasl` start from OTP's own boot script. The bar:
   - **27 of 27** of AtomVM's library tests on OTP's own libraries, also when garbage is collected at every chance and with turns of 7
     reductions. With 0.2 it was 18.
   - All programs that OTP's own `erlexec` starts have the same output, error output and exit status as with `beam.smp`. There were 50 of
     them, now it is **78 of 78**.
   - The same processes, applications and tables are there after booting.
2. **What the libraries call. Done.** Every function that a module of `kernel` or `stdlib` imports from the emulator exists, or stands in
   [a list](../compat/otp/absent.tsv) with the stage that brings it. 422 of the 469 that OTP and Elixir import are there. It was 303. Against
   OTP, and without a difference:
   - `ets`, all of it. The bar was 100,000 generated calls, it is **120,000**.
   - `re`, by [an engine written in Blood](../regex/README.md): **100,000** generated patterns with subjects and options in the engine, and
     60,000 calls of the module `re`.
   - `zlib`, files, `atomics`, `counters`, `persistent_term`. The bar was 20,000 generated steps, it is **70,000**. Reading packets, 60,000 more.
   - OTP's compiler compiles the modules of `stdlib` here and writes the same `.beam` files: **all 96** of OTP 28.5 and **all 98** of OTP 29.1.2.
3. **`erl_nif`. Done.** All 180 functions of `erl_nif.h` (ADR [14](decisions/0014-native-libraries.md)). A test library calls each of them, with the
   same answers as on OTP: **61,026** calls. **`crypto` and `asn1` of the installation load
   unmodified.** The bar was 100,000 generated calls that answer as on OTP, it is **120,000**. Damaged use is not in it: a native library
   can crash the BEAM, and it can crash this VM.
4. **`erl_driver`. Done.** All functions of `erl_driver.h`, 108 in OTP 28 and 110 in OTP 29 (ADR
   [15](decisions/0015-ports-are-processes-with-drivers.md)), with the driver of `runtime_tools` that writes trace files and a test driver, loaded by
   `erl_ddll`. The test driver calls each function and does the same as on OTP: **53,016** calls. Programs of the operating system behind ports came
   with it, a part of 0.4: **961** pieces of random work with them.

**Finished when** all four hold and the gate is passed. **All four hold, and the gate but for one of its limits.**

### The gate of 0.3

Set before anything of it was measured, except for the first line, which was measured once when OTP booted.

| Measured | To pass | Result |
| --- | --- | --- |
| From `erl -noshell` to the end of `halt()` | At most the time of the BEAM without JIT | 0.053 seconds, and there 0.069 |
| Processes, messages and sequential code, the 28 programs of 0.2 | At most 10% slower than in 0.2, each of the two means | 6% slower, 8% faster |
| `ets`: insert, look up, select, over the four kinds of tables | At most 2 times the BEAM without JIT | 1.42 |
| `re:run/3`, patterns as programs have them | At most 3 times. There it is a C library that was tuned for decades | 1.32 |
| A call of a function in a native library, with an integer in and out | At most 2 times the BEAM without JIT | **3.65: missed** |
| `crypto:hash/2` and `zlib:compress/1` of 1 MB | At most 1.2 times: the work is done by the same library | 1.03 and 1.01 |

**The limit for a native call could not be met by the interpreter of that day:** its loop around the call took 17.8 of the 26.6
nanoseconds that the limit allows, before anything was called. Two things can change that: a faster loop, which 0.6 asks for anyway, and
compiled code in 0.7. So the limit is not dropped, it is now a part of the gate of 0.6. [A faster loop](decisions/0016-a-second-loop-for-sequential-code.md)
came right after the gate and brought the call to 2.73 times, and sequential code from 3.1 to 2.1 times the BEAM without JIT.

These are the numbers of the gate. [The README](../vm/README.md#speed) has those of now.

**Three programs became more than 10% slower than in 0.2**, and each has its reason:

- `timers`, 46%. In 0.2 a timer counted from the last look at the clock, which could be the start of the turn. After a long call it went off up
  to 40 milliseconds early. Now every timer looks at the clock. It is still faster than on the BEAM.
- `patient`, 12%. The same for `receive` with a timeout.
- `spawn_linked`, 11%. A turn has more around it since native libraries and drivers can ask for something at its end. Its samples show 11%
  of the time there, and a process that only starts and ends has little else.

**Would stop the project** if a native library could not get stable addresses for binaries and resources while heaps move, or if one
that calls back from its own threads could not be made safe.

## Done: 0.2, AtomVM parity

The guest engine runs every BEAM module that AtomVM can run. AtomVM is an independent VM for microcontrollers. It has shown that this
much is a useful whole, and its tests run on OTP too. What it amounts to was counted, not guessed, in
[compat/atomvm](../compat/atomvm/README.md): **124 opcodes and 257 built-in functions**.

**In**, in this order. Each stage has a count of its own:

1. **Sequential code: 377 tests. Done: 377 of 377**, with modules from OTP 28 and from OTP 29, and with garbage collected at every
   chance. [`vm/`](../vm/README.md) is a loader from the reader in `beam/` to an internal instruction form, an interpreter,
   floats, bit strings, maps, funs, references and big integers. 209,000 generated calls of built-in functions show no
   difference from OTP. The reader has moved to OTP 29.
2. **Processes: 81 tests. Done: 81 of 81**, again with both releases and with garbage collected at every chance, which makes 458 of 458.
   Links, exit signals, monitors, aliases, selective receive, priority messages, timers, names, suspending, `spawn_opt` and
   `spawn_request`, loading and replacing code, `on_load`, AtomVM's part of ETS, and a port that runs a program. 368 programs with
   processes behave as on OTP, 60 of them random, also with turns of 7 reductions. The structures are made for
   [several cores](decisions/0012-one-scheduler-per-core.md).
3. **Its libraries: 27 tests. Done: 27 of 27**, which makes 485 of 485. `gen_server`, `gen_statem`, `supervisor`, `logger` and others
   as AtomVM ships them. The bar asks for no more. On OTP's own libraries 18 of the 27 passed at that time. The other nine needed a
   running `init` or `kernel`, which is where 0.3 started.
4. **Generated calls. Done.** OTP's own `lists`, `maps`, `string`, `binary`, `gb_trees`, `gb_sets`, `orddict`, `queue`, `rand` and
   `base64`, unmodified, against `erl`, exceptions included. The bar was 100,000 calls without a difference. It is
   [266,200 of these ten](../vm/README.md#result) and 305,800 with nine modules more.

Links, monitors and exits are signals from one process to another and wait their turn behind messages already sent. The runtime's
core stays as it is, and the engine for BEAM code keeps its half of each link in the process that owns it (ADR
[12](decisions/0012-one-scheduler-per-core.md)).

Two differences that a program can see were nothing but work and are gone: maps above 32 keys are trees, and `erlang:phash2/1,2` gives
the BEAM's numbers.

**Finished when** the count is 485 of 485 with no native trap, the vm tests with modules from OTP 28 and from OTP 29, stage 4 holds and
the gate is passed. **All of it holds.** So this project may say that it runs BEAM code: these modules, and no others.

**The gate is passed.** Spawning and messages take [0.78 of the time](../vm/README.md#processes-and-messages) of the BEAM without JIT, over
fifteen programs, and sequential code [3.4 times](../vm/README.md#sequential-code). The limits were 2 and 4. No program became more than 5%
slower since stage 2. A part of the first number is a head start, because this VM does not have to protect anything from other cores
yet. **Against the JIT, which the replacement has to beat in the end, sequential code took 6.3 times as long.** These are the numbers of that day.
[The README](../vm/README.md#speed) has those of now.

**Would stop the project** if interpretation in safe Blood turned out so slow that OTP's own test suites could not be run in a
day, or if offsets instead of pointers made terms unworkable. **Neither looks likely now.** Offsets caused no trouble: a
message moves into another heap by adding a number to its words. OTP's suites themselves have not been run.

## The test ladder

Each rung is climbed as soon as the stages under it allow. 0.6 is finished when all four hold.

| Rung | Whose tests | Needs |
| --- | --- | --- |
| 1 | AtomVM's: 485 | 0.2 |
| 2 | OTP's own for the emulator: the 103 suites in `erts/emulator/test`, then those of `kernel` and `stdlib` | 0.3 for `common_test`, 0.4 for files and ports |
| 3 | Elixir's, with `elixirc` running here | 0.4, stage 1 |
| 4 | Those of the application of ADR 2: the final test | 0.4 as far as it gets, and then all |

A suite that tests how the BEAM is built and not what it does, such as its allocators, is listed with that reason. Nobody drops a
failing test in silence: the count is always of all.

## What AtomVM leaves out, and where it comes

| Left out by AtomVM | How it was seen | Gap | Stage |
| --- | --- | --- | --- |
| Half of the built-in functions | 239 of the 469 that OTP and Elixir import | G3 | 0.3: 167 of them. The rest [each with its stage](../compat/otp/absent.tsv) |
| Regular expressions, `atomics`, `counters`, `persistent_term` | None of their functions exist | G3 | 0.3, stage 2: done |
| Replacing and purging code, `on_load` | Its documentation; an opcode it lacks | G5 | 0.3, stage 1: done |
| Applications as OTP starts them, and the full `kernel` and `stdlib` | "currently very limited", its documentation | G5 | 0.3, stage 1: done |
| NIFs loaded while running | They "need to be linked with the VM", its documentation | G8 | 0.3, stage 3: done |
| Most of ETS: ordered sets, traversal, matching, match specifications, table information, fixing | 32 functions absent. Its source says that `ordered_set` is not supported | G4 | 0.3, stage 2: done |
| Files and sockets as OTP's libraries expect them | It has its own. 9 of its tests need a network and are not in 0.2 | G6 | Files: 0.3, stage 1: done. Sockets: 0.4, stage 2: done |
| Ports to external programs | Ports are drivers linked into it | G7 | 0.3, stage 4: done |
| Cryptography and TLS | It has them through MbedTLS. 8 of its tests are not in 0.2, since here they wait for OTP's own library | G9 | `crypto` 0.3, stage 3: done. TLS 0.4, stage 2: done |
| Distribution | Partial | G12 | 0.6 |
| Dirty schedulers | Its documentation | G8 | 0.5 |
| Running the Erlang and Elixir compilers | Not tested by it | G5 | Erlang's: 0.3, stage 2: done. Elixir's: 0.4, stage 1 |
| Tracing | Partial: processes and calls, not ports | G12 | 0.6, rung 2 |
| Native records of OTP 29 | Nothing there | G12 | 0.6, rung 2 |
| Speed | "much slower than BEAM, even with JIT compiler enabled", its documentation | G11 | the gates, 0.5, 0.7 |

## Notes on the later stages

- **0.5** adds no new structures to processes, mailboxes and heaps. Those have to be right from 0.2 on (ADR
  [12](decisions/0012-one-scheduler-per-core.md)).
- **0.6**: an address needs room for a node.
- For **0.7**, the loader already reads the version and entry count of the `Type` chunk when present.
  The [optional JIT](../vm/README.md#optional-jit) writes machine code into executable pages.
  The interpreter handles instructions that the generated code leaves to it.
