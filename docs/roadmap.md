# Roadmap

**Replace the BEAM and ERTS so existing Erlang and Elixir programs can run unchanged.**
Bleam aims to take over the stock emulator's work, including scheduling, memory,
built-ins, native interfaces and code execution. Keep the languages, compilers
and OTP applications unchanged. Run the same `.beam` files on Bleam and official
Erlang/OTP and compare what programs observe. Implement the runtime here,
following OTP's file formats, native interfaces, protocols and behaviour.
[ADR 1][adr1] · [ADR 11][adr11] · [OTP's assembler][asm] · [NOTICE](../NOTICE)

**M5 is open.** The [last complete timing table](#open-speed-work) still has **18 likely
dealbreakers at one scheduler and 19 at four**. The main compatibility measure is
the [weekly pass rate for each of OTP's own test suites](#weekly-otp-common-test-gate).
M6 still has suite differences. The [final application gate](#the-test-ladder) remains open.

[Milestones](#milestones) · [Speed](#speed-ladder) · [beam-blood](#bringing-in-beam-blood-results) ·
[Blood compilation](#compiling-beam-modules-with-blood) · [OTP dependencies](#what-still-comes-from-otp) ·
[Acceptance](#the-gate) · [Risks](#open-risks)

## What the evidence supports

Reviewed against [Bleam `62603dd`][snapshot], [Blood 0.0.26][blood], [OTP 29.1.2][otp]
and [beam-blood `08b5ceb`][fork]. **Verified** means a cited decision, implementation
or recorded result supports that specific statement. **Partly verified** marks limited
coverage or evidence from another tree. **Unverified** means a proposal or an unmet gate.
A past pass applies only to its inputs and revision. See [project goals][goals]
for the measurement record.

**Quick check on every change.** Run [Bleam's 312 cases][principles] against
stock OTP with Bleam's JIT off. The [record at `de1a101b`][conformance] shows
419/419 development tests and 312/312 matching answers. **312/312 covers
Bleam's own comparison set only.** It gives no result for OTP's Common Test suites.

| Direction | Verdict and reason |
| --- | --- |
| Replace the runtime | **Verified** as the goal. [ADR 13][adr13] puts Bleam in the `beam.smp` slot. OTP's [BeamAsm][beamasm] is part of the engine being replaced. Matching the file format alone cannot establish compatibility. |
| Keep the interpreter first | **Partly verified.** The [default and deciding mode][principles] is interpreted. Determinism needs controlled inputs and scheduling. Bleam already has an [optional load-time JIT][jit]. [ADR 14][adr14] governs native libraries. |
| Compile selected BEAM code with Blood | **Partly verified.** [A separate fork experiment][generator] emits Blood for selected operations. General translation, automatic ownership of guest data and a speed advantage for Bleam are unverified. |
| Rewrite the compilers and standard library | **Unverified benefit.** [ADR 11][adr11] explicitly excludes both. [Reconsideration](#a-separate-decision-about-compilers-and-libraries) would need a new decision backed by a measured problem. |

## Milestones

M1–M6 here are shorthand for the work of [stages 0.1–0.6][history]. The stages
overlap. The [original gap list][gaps] explains their scope. [Project goals][goals]
adds the M5 timing gate and records results from a separate M6 development line.

### M1 · 0.1 · Runtime and engine boundary

**Verified.** A single scheduler, mailboxes, supervision, reclamation and budgets
work with native actors and a toy guest interpreter through [one engine interface][adr3].
[Four finite models][models] cover mailboxes, scheduling, edges and restart intensity.
Their proofs apply at the stated sizes. [Runtime comparisons][inv] and the
[benchmarks](benchmark_methodology.md) exercise the implementation separately.

<a id="done-02-atomvm-parity"></a>

### M2 · 0.2 · AtomVM parity

**Verified for the pinned corpus.** Bleam [reads](../beam/README.md) and interprets
the same modules used on OTP. The [485 matching AtomVM tests][adr10] comprise
377 sequential cases, 81 process, loading and port cases, and 27 library cases.
[Generated calls][vmresults] also compared values and exceptions on OTP's own modules.
This establishes the original gate only. A reader accepting a file says little about
which imported functions will work.

<a id="done-03-otp-itself-and-native-code"></a>

### M3 · 0.3 · OTP boot and native code

**Verified for the recorded comparisons.** [Bleam starts `erl_init`](../vm/boot.blood).
OTP's [`init`][init] reads the boot script that starts applications including
`kernel`, `stdlib` and `sasl`. The [earlier VM report][vmresults] records 92/92
boot cases and byte-identical compiler output for all 96 `stdlib` modules on OTP 28.5
and 98 on 29.1.2. It covers ETS, files, [regular expressions](../regex/README.md),
ports, and unmodified `crypto` and `asn1` libraries. The [NIF][adr14] and
[driver][adr15] tests exercise both C interfaces. The [native call speed limit](#the-gate-of-03)
remains a requirement.

<a id="now-04-elixir-sockets-and-the-application"></a>

### M4 · 0.4 · Elixir, sockets and the application

**Partly verified.** [Socket results][vmresults] cover 50,477 driver steps, 19,674
lower-level steps, TLS in both directions and 251 matching OTP 28.5 suite outcomes.
Those include 46 skips and 10 failures on both sides. The [Elixir comparison][elixir]
matched 456/456 ExUnit, 278/278 IEx, 7,444/7,445 Elixir and 925/928 Mix outcomes.
These are earlier runs. Repeat the mismatches on current code.

**Still required.** Use the installed scripts and compile Elixir's six applications
on Bleam. Compare the files and each test result with stock. Repeat with the packages
needed by the application, including native dependencies, and run the ten package
suites selected by dependency coverage. From a clean build, compare the application
output, boot and collect all test differences. This early run finds gaps for M6.
Keep the [0.4 performance limits](#the-gate-of-04).

### M5 · 0.5 · Several schedulers and speed

**Partly verified.** [Multiple queues][smp], work stealing, [priorities][adr18],
migration, shared binaries and [dirty CPU and I/O workers][adr17] are implemented.
The [earlier parallel comparison](../vm/README.md#earlier-linux-smp-follow-up) failed
all ten configurations despite matching many individual calls. All earlier tests
must pass at one, two and all available cores. Check [stress and scaling][stress],
close the timing misses and recheck growth with input size.

### M6 · 0.6 · Distribution and the full suites

**Partly verified.** [Distribution and recovery](../compat/dist/RESULTS.md) matched
1,054 of 1,056 substitutions across JIT-off and JIT-on runs. Both OTP 28.5 reconnect
differences occurred with Bleam's JIT on. Keep them even though a separate stock control
reproduced the symptoms. Tests used same-release peers on isolated IPv4 loopback.
[OTP 29 record handling](../vm/record_code.blood)
and [port tracing](../vm/trace_ports.blood) now have implementations. Verify their
coverage against the suites before closing the older gaps.

[Separate M6 records][conformance] show 357/357 units in each of three builds,
585/585 node checks and 408/408 stress checks at `255bcc7fd593`. The wider OTP run
at `b4db3259745b` had 5,584 of 6,281 equal, 546 different and 151 open. Equal
outcomes can include shared failures and skips. Neither result certifies current
main. Finish the [test ladder](#the-test-ladder), including
unmodified stock peers, and account for every outstanding result.

### Opt-in isolates, virtual time and replay

- **Verified within the embedding API.** Each [isolate](isolates.md) owns its VM,
  code, atoms, mailboxes and budgets. Explicit one-way named routes copy permitted
  data and translate atoms by spelling. The sender pays for planning, the receiver
  only for delivery. Check refusals, [cancellation](../vm/isolate_cancel_quota_tests.blood)
  and [work limits](../vm/isolate_work_tests.blood). The [28 focused tests][conformance]
  passed at `de1a101b`. One operation can overrun a limit.
  This gives logical budgets without operating-system containment.
- **Verified for closed runs.** The [manual clock](../vm/clock.blood) advances between
  turns. When all queues are idle, the runner advances to a deadline or follows scripted
  steps. A seed varies turn budgets on [one scheduler](../compat/replay/README.md)
  or also chooses a [serial order across queues](replay_multi.md). Fix the build, modules,
  arguments, paths, seed, budgets and inputs. Compare full traces, both output streams
  and exit status on repeat. [Code loading and shutdown](../compat/replay/parity.md),
  [timer ties](../compat/replay/timer_prop.md) and [selective receives](../compat/replay/mailbox_shrink.md)
  have dedicated probes.
- **Partly verified for live behaviour.** The [closed handover experiment](../compat/replay/peer_load.md)
  reproduced [20/20 records][conformance]. [Live handovers](../compat/replay/peer_load.md#loaded-results)
  still need matched unloaded controls. Check who acquired the socket as well as the
  message order. A seed cannot recover kernel readiness, external callbacks or thread races.

## Open speed work

**Verified record.** At `1d2d988edc6e` all 960 answers matched. The [last complete
table recorded in project goals][workloads] flagged 19 distinct cases, 18 at both
scheduler counts and one at four alone. The five changes below landed after that
table. The fixes are verifiable in source. **Their effect on those timing counts
is unverified.** The [groups][nightly] are hypotheses about cost.

| Suspected cause | 1 scheduler | 4 schedulers | Change on main | What to isolate next |
| --- | ---: | ---: | --- | --- |
| Map lookup and key order | 6 | 6 | [Validate remembered atom positions in flat maps][lookup] | Count probes and repeated key comparisons separately from value comparisons. |
| Map construction and copying | 4 | 4 | [Copy unchanged node layouts in one pass][buildmap] | Count copied words and separate binary construction. |
| Boxed and structural equality | 3 | 3 | [Reuse headers and skip identical bit ranges][equal] | Separate identity hits from deep walks. |
| Dispatch and register access | 3 | 3 | [Specialize swaps and combine overlapping pairs][swap] | Count remaining sequences that could share one dispatch. |
| Client processing and waiting | 2 | 3 | [Reuse the monitor lookup when flushing replies][monitor] | Separate client CPU, server work and time waiting. |
| **Likely dealbreakers** | **18/480** | **19/480** | **37 case and scheduler pairs** | **M5 and release require zero in both columns.** |

**Verified follow-up.** The [calibrated instruction sample][workloads] on `82a0e540`
found that Bleam still retired more instructions than stock in all 37 flagged positions.
All answers matched. That comparison measures the whole interval. It cannot attribute
the cost to a particular path, establish a before-and-after improvement or measure
time spent waiting. Start with the 12 lookup and ordering rows.

## Speed ladder

1. **Verified baseline.** Keep the interpreter on by default and the JIT off for
   deciding runs. [Startup](../vm/cli/main.blood) and the [mode check](../scripts/gate.py)
   enforce different parts of that rule. Use [closed replay](replay_multi.md) for
   repeatable scheduling. Ordinary parallel runs can interleave differently.
2. **Verified technique.** Specialize common operands and fuse frequent instruction
   sequences into superinstructions. The [swap pair][swap] already does this.
   Keep the general instruction available at every valid entry point. [ADR 16][adr16]
   requires the same reductions and collection points as `--plain`. Compare memory
   as well with [the inside tests](../compat/inside/run.py) and compare cycles after
   a change to `fast`.
3. **Unverified until isolated.** If generated code dominates a measured path, reduce
   it to a Blood [experiment](../experiments/README.md), inspect the emitted LLVM
   code and compare identical work before and after a compiler fix. Document it in
   [feasibility](blood_feasibility.md) and take the reproducer upstream. [Blood #1428][issue]
   is a [nested `match move` refusal][upgrade] on this pin. Its [reproducer](../experiments/match_move_result) supplies no
   evidence of a runtime slowdown. Change the pin only at a [milestone][principles].
4. **Partly verified route.** Try [offline compilation](#compiling-beam-modules-with-blood)
   for measured hot code. This tier must generate no machine code at runtime.
   Bleam's existing [x86-64 and arm64 JIT][jit] compiles at module load and remains
   a separate experiment. Its [comparison](../compat/jit/reductions.py) accounts
   for collection work separately because collection points can differ.
5. **Verified measurement rule.** Check answers first at every step. Use the
   [fixed 48 cases](../bench/vm/nightly-48.tsv) at one and four schedulers with
   **both JITs off** for repeatable retired user instruction counts. Compare the
   unchanged build, one change and stock with the same input. Prove the changed
   path ran. Report regressions and inconclusive counts. Reserve timing for quiet
   conditions and the [full table](#the-gate) for milestones.

## Bringing in beam-blood results

**Verified sources, unverified impact here.** Review [the fork since the shared
revision][forkdiff] whenever it publishes a change. Keep the source revision,
compiler, execution mode, test and reported losses with each candidate.

| Candidate | First check on Bleam |
| --- | --- |
| [Count port relays during literal retirement][retire] | With live ports, compare the participants [counted and notified](../vm/reclaim.blood) and check that held literals survive replacement and purge. |
| [Trace packed driver sends][trace] | Compare [the send path](../vm/libraries.blood) with stock for event count, recipient, payload and ordering. |
| [Index uniform mailbox prefixes][mail] | Compare repeated selective receives with today's [interpreter](../vm/exec.blood). Include empty, shallow, deep and mixed queues, priority arrivals, timeouts and FIFO order after draining. |
| [Scheduler, send and timer changes][crew] | Try one change at a time. Check wake-ups, timer delivery, budgets and scaling under contention. Keep JIT-only results separate. |

The [fork's mailbox report][mailreport] used Blood 0.0.27 with the JIT on.
It reports gains on deep uniform queues and losses on shallow queues and ping-pong.
Run the controls again on Bleam's pin with the JIT off.

Follow the [research procedure][research]. Reproduce a failure or cost locally,
write the smallest regression, implement the idea independently and credit its
source in [NOTICE](../NOTICE) when adopted. Compare with the unchanged tree and
OTP. For shared state include [stress and ThreadSanitizer][stress]. Keep a
correctness fix on matching behaviour. Claim a speed win only after the
[measurements][nightly] support it. Record rejected changes and why.

## Compiling BEAM modules with Blood

**Partly verified outside Bleam.** On the fork's separate `experiments/aot`
branch, the [offline generator][generator] uses Bun, TypeScript and OTP's
`beam_disasm` to select integer paths for Blood 0.0.26.
The [build][aotbuild] compiles generated Blood into the VM. Its [interpreter][aotexec]
can resume when a guard or budget prevents completion. The [published comparison][aotreport]
reports 17 matching answers and two faster workloads against OTP 29.1.2 with its JIT.
The exact inputs and raw logs are unavailable in that snapshot. These totals
neither isolate the effect of compilation nor establish a Bleam result.

### What Blood 0.0.26 supplies

| Capability | Evidence and limit | Next experiment |
| --- | --- | --- |
| **Verified** native optimization | [Release options][options] include link-time and profile-guided optimization. [Loop rewrites][loops] and [copy-to-move specialization][moves] operate on Blood code. | Inspect generated code for one measured BEAM loop. Separate translation cost, compilation time, code size and steady-state performance. |
| **Partly verified** message moves | [Ownership][ownership] and [linear messages][adr5] protect owned Blood payloads. A [guest term](../vm/term.blood) can be a copyable offset. [Sending](../vm/signals.blood) can copy a graph into a fragment and then move the fragment. | Prove exclusive ownership of the whole transferable allocation, including nested references and lifetimes. A last register use cannot establish that. Keep the copy path for aliases, retained data and uncertain cases. Check refusal, collection and purge. |
| **Verified** replaceable services | Blood can substitute [clock and file services][effects] through [clock][clock] and [filesystem][fs] implementations. Bleam already drives time explicitly. [ADR 4][adr4] keeps effects outside the runtime. | Supply recorded file replies at the VM boundary. Reject missing inputs and compare complete replay traces. Service substitution alone cannot capture a live run. |
| **Verified** finite models | [`pkg/verify`][verify] distinguishes completed proofs, bounded searches and unknown results. Bleam [models][models] include a [comparison](../models/otp_intensity.escript) with OTP's [supervisor][supervisor]. | Model one more protocol, such as monitor cancellation racing an exit. State the bounds and compare each transition with Bleam and observable outcomes with stock. No proof of arbitrary OTP behaviour follows. |
| **Verified** incremental checks | [Compiler caching][incremental] reuses earlier work. Even [native image reload][hot] only preserves certain state across builds. Neither implements OTP's [current and old code][oldcode]. A local call can stay in old code while an external call resolves to the current version. | Use incremental builds for development. Keep [publication and purge](../vm/versions.blood) in Bleam. Test suspended frames, local and external calls, funs, failed `on_load` and [literal holders](../compat/literals/run.py). |

### 0.7 trial and stop rules

**Unverified proposal.** Build an opt-in ahead-of-time (AOT) tier in three steps.
The interpreter stays available for every module. Tools such as `mix test`
can [compile and load fresh code while running][adr1].

1. Start from the **same stock module bytes** as the interpreter. Use Bleam's
   [reader](../beam/module.blood) and [loader](../vm/load.blood) to emit Blood for
   a small, allocation-free integer loop. This removes the prototype's extra
   disassembler dependency. The [type reader](../beam/tables.blood) reads the
   optional `Type` header and count. Handle stripped files. Guard assumptions
   about values even if the compiler supplied hints.
2. Compile offline with [the pinned compiler](../scripts/install-blood.sh). Bind the
   result to the exact module contents, target, compiler and VM interface version.
   On a mismatch or an unseen load, interpret. Preserve registers, stack, instruction
   position, exception handling and remaining budget on every exit. Resume before
   an unperformed operation so no side effect runs twice. Publish changes between
   turns and retire code with its module version [under the scheduler rules][adr17].
3. Demonstrate entry and fallback. Run identical bytecode and inputs interpreted,
   compiled and on stock OTP. Include overflow, wrong types, short turns, tracing,
   collection, code replacement and purge. Check answers, exceptions, effects and
   Bleam's accounting. Stop on divergence. Extend coverage only after a measured
   benefit over the interpreter. Repeat the ladder and compare with stock's JIT
   before claiming the final speed goal.

**Unverified alternative.** BEAM-to-Blood supersedes Erlang-to-C in this plan.
Source translation would still need a VM for existing binaries and code created
after startup ([ADR 1][adr1]). No head-to-head speed comparison with a C
translator is claimed.

## What still comes from OTP

**Verified boundary.** [Packaging](../scripts/otp.sh) can replace the stock
emulator without running it. It still links to an OTP installation. A [direct
module run](../vm/README.md) can already run with only the modules it calls.
Even some `erlang` functions live in Erlang modules. A self-contained release
can ship OTP files and dispense with an installed copy while still relying on
OTP code.

The middle column describes current evidence. The last column gives the exit
test or the reason to retain the dependency. Future removals are **unverified**
until the test passes.

| Dependency | What Bleam uses today | Can it go, and when? |
| --- | --- | --- |
| Stock emulator and JIT | **Verified.** [Packaging tests](../compat/otp/package.sh) cover a missing or unreadable donor emulator. Bleam runs the instructions itself. | Already unnecessary for execution and packaging. Keep a separate stock installation for comparisons. |
| Building the VM | **Verified.** [Blood](../scripts/install-blood.sh), the [CLI](../vm/cli/package.blood), [native bridge](../vm/nif/package.blood) and [linker wrapper](../scripts/linux-clang) build without linking ERTS. | No stock engine or OTP headers required for that build. C tooling, zlib and OpenSSL are independent dependencies. [zstd and SCTP](../vm/README.md#what-is-different-from-the-beam) have separate library and platform requirements. |
| Generated tables and fixtures | **Verified.** [Opcode generation](../beam/gen_opcodes.escript) uses OTP's `beam_opcodes` from [the instruction definitions][genop]. [Embedded fixtures](../vm/fixtures/README.md) use `erlc`. | Already checked in for normal builds. Keep matching release tools for regeneration and [reader comparison](../beam/README.md#what-is-compared), including `beam_lib`, `beam_disasm` and its source. |
| `erlc`, `elixirc`, Mix and compiler modules | **Verified** for stock files and the [Erlang compiler comparison](../compat/otp/compile.py). OTP's [`erlc` front end][erlc] calls Erlang code. Elixir supplies its own tools. | Prebuilt releases can omit tools unused at runtime. Keep them for source builds, macros, tests and runtime compilation. Prove the same files can be produced on Bleam in M4/M6. Stock bytecode input stays mandatory. |
| Launchers and release layout | **Verified.** The [packager](../scripts/otp.sh) copies `erl`, [`erlexec`][erlexec], `erlc`, `escript` and other tools. It links libraries and release data and preserves build choices such as [SCTP](../scripts/otp-sctp.mk). | After M4/M6, test a relocatable bundle with the donor tree absent. Replace individual native launchers only after matching flags, startup, paths, output, exit status, releases and tool invocations. Keep the drop-in route. |
| Preloaded code, boot files and applications | **Verified.** [Bleam](../vm/boot.blood) loads [preloaded modules](../vm/load.blood) including `erl_init`. OTP's [`init`][init] reads the boot script. The code server, purger, `kernel`, `stdlib`, `sasl`, compiler, `ssl` and other applications come from the release as needed. | Bundle the matching modules, boot scripts, application metadata, configuration and resources at the same packaging gate. Keep the original modules under [ADR 13][adr13], including on the compiled path. |
| Native libraries and drivers | **Verified for tested binaries.** Bleam implements the [`erl_nif`][nif] and [`erl_driver`][driver] interfaces. OTP or the application supplies libraries such as `crypto`, `asn1`, `wx` and trace drivers. | Ship the matching binaries and their dependencies where required. Rewriting them is outside [ADR 11][adr11]. Keep binary compatibility, [layout checks](../compat/otp/layout.c) and unmodified library tests across releases. |
| External helpers and ports | **Verified.** OTP can start [`inet_gethost`][resolve] for name resolution. [Node tests](../compat/dist/run.py) also stage `erl_child_setup`. Bleam [starts port programs itself][adr15]. | Supply the helpers a release actually invokes. Replace native helpers after M6 only with matching resolution, port, failure and shutdown behaviour. Programs requested by applications remain their dependencies. |
| Distribution | **Partly verified.** [Test carriers](../vm/dist/bleam_dist.erl) use kernel headers, `net_kernel`, `auth` and [OTP handshake code][handshake]. [Node checks](../compat/dist/README.md) use EPMD for discovery and stock peers. | M6 must test ordinary carriers, peer combinations and recovery. Package or replace the discovery executable after interoperability tests. Retain the protocols, external term format and stock-peer checks. |
| Independent oracle and test tools | **Verified.** [Verification](../scripts/verify.sh), [VM comparisons](../vm/check.sh), [Common Test](../compat/otp/suites.py), [AtomVM setup](../compat/atomvm/setup.sh), models and [benchmarks](../bench/vm) use stock tools, headers, sources, suites or binaries. | Keep matching OTP and Elixir releases, test tooling including rebar3, and OTP with and without its JIT for validation. These can stay outside deployed releases. Never ask stock to execute a missing operation on Bleam's behalf. |

### A separate decision about compilers and libraries

**Unverified benefit, outside the accepted scope.** A compiler written in Blood
would add a second producer of bytecode. It could never make existing stock files
optional. Rewriting `stdlib` would give the project a second implementation to
keep in sync with the very programs used to test the VM. First run the shipped
compilers on Bleam and try compiling their unchanged output ahead of time.

Revisit after **1.0** only if a reproducible blocker remains, such as an inability
to bootstrap a required release without the donor tools. Require a new decision
against [ADR 11][adr11]. A separate experiment would have to load stock output
on Bleam, run its own output on stock, compare files under deterministic builds,
diagnostics, metadata, code upgrades and the original suites, and preserve the
stock path. No rewrite is scheduled.

## The gate

**Verified policy.** [ADR 11][adr11] requires published results against OTP with
and without its JIT. Fix limits before measuring and explain each slowdown over
10% from the previous gate. Keep the [benchmark rules](benchmark_methodology.md#the-rules).
Measure spawn, exit, memory with 100,000 live processes, ping-pong, rings,
many-to-one sends, message sizes from one word through 100 KB, selective receive,
timeouts and sequential programs. Repeat at one, two and all cores from M5 on.

**M5 and release.** Run [the mode check](../scripts/gate.py) first and retain
its output. Compare Bleam's interpreter to **stock OTP 29.1.2 with its shipping
JIT**. Require exactly one matching answer for each of 480 cases at each of one
and four schedulers. Missing or duplicate rows invalidate the table. Use the
[difference in medians][workloads]. Treat at most 1 ms or 5% extra as a wash.
Otherwise flag 250 ms added for interactive work or 500 ms for batch work.
Publish previous and new counts, resolved rows, new misses and reclassifications
by group. Require **zero likely dealbreakers at both counts**. A separate JIT-on
experiment reached zero in both columns. It cannot close this interpreter gate.

### Historical limits and outstanding gates

**Verified history** from the [original gates][history] and [VM measurements](../vm/README.md#speed).
Ratios below are Bleam time divided by stock time without JIT unless stated otherwise.
The old numbers carry no current performance claim.

- **0.2 passed.** Processes and messages measured 0.78× against a 2× limit.
  Sequential code measured 3.4× against 4×.
- **0.5 scaling proposal, unverified.** Spawning and messaging should achieve
  at least 70% of stock's gain from the same cores. Recheck the [size sweeps][workloads]
  separately from fixed-size speed.
- **0.6 proposal, unverified.** Sequential work and a native call should each
  take at most 2× stock time. The native limit carries forward from 0.3.
- **0.7 and 1.0, unverified.** Repeat the ladder on the interpreter and with
  offline compilation enabled, across scheduler counts. Measure hot modules
  against the shipping JIT. The [final speed goal][adr11] is to beat it.
  Agree on workloads and margins before the run. Clearing M5 alone cannot show a lead.

### The gate of 0.3

**Verified historical miss.** [The gate record][m3gate] reports startup in
0.053 s against 0.069 s, process and sequential means within the 10% allowance,
ETS at 1.42× (limit 2×), regular expressions at 1.32× (3×) and hashing and
compression at 1.03× and 1.01× (1.2×). The integer native call took **3.65×**
against 2×. The [faster loop][adr16] brought it to 2.73×. Keep the recorded
timer, timed receive and linked spawn regressions with the comparison.

### The gate of 0.4

**Partly verified.** Repeat the [eight one-scheduler measurements][m4gate] with
both JITs off. Messaging at `1d2d988edc6e` missed the 0.909× limit.
Refresh the other seven rows before a verdict.

| Measure | Limit |
| --- | --- |
| Processes and messages, sequential programs | Geometric means ≤ 0.909× and ≤ 3.41× respectively |
| Compile Elixir, peak memory while compiling | Time ≤ 2.5× and peak memory ≤ 2× stock |
| Load, call and purge 20,000 times | Last 1,000 use no more memory than the first 1,000 |
| TCP round trip of 100 bytes, one-way transfer of 1 GB | Each ≤ 1.5× |
| Phoenix HTTP page without a database | ≤ 2× |

Keep the [original stop conditions][elixir] for compiler memory and a one-day
single-core application build. A measured miss calls for investigation and a
named follow-up stage. Effort alone never shrinks the goal.

## What AtomVM leaves out, and where it comes

**Verified scope** from [ADR 10][adr10] and the [gap analysis][gaps]. M2 covers
G1 and much of G2. M3–M4 add OTP boot, built-ins, ETS, loading, files, sockets,
ports, native libraries and TLS (G2–G9). M5 covers concurrent operation, dirty
work and scaling (G8, G11). M6 covers remaining built-ins, application behaviour,
tracing and distribution (G3, G5, G10, G12). Check the [current inventory](../compat/otp/functions.py)
against [the gap list](../compat/otp/absent.tsv) for each release. Listing a
function says nothing about edge cases. M5 and 0.7 both address G11.

## Open risks

- **Verified gaps.** [Recorded differences](../vm/README.md#what-is-different-from-the-beam)
  include loader, native and platform-specific behaviour. Keep original failures
  when a stock-only repeat also fails. Track each difference with a minimal case,
  its reason and the stage that will close it. Never relax an [invariant][inv].
- **Partly verified concurrency.** [Publication and lock order][adr17], native calls
  during reload, starvation across [priority classes][adr18] and live shutdown
  need real parallel tests. [Experimental distribution](../compat/dist/README.md)
  has unbounded queues and limited transport coverage. Keep it in isolated tests.
- **Verified limits of containment.** A [native library][adr14] can crash the VM.
  [Blood traps and stack exhaustion](failure_model.md) can escape guest supervision.
  Keep guest error checks ahead of trapping operations and rerun [upgrade checks][upgrade]
  at each pin change.
- **Unverified long-run behaviour.** Finish the [fixed-build soak][operations].
  Record duration, load, memory after warm-up and over time, peaks, errors, crashes
  and restarts. Start over when the measured build changes.

## Weekly OTP Common Test gate

**Acceptance policy.** Every week, run OTP's own unmodified Common Test
(`common_test`) suites on Bleam and the matching stock OTP release. This gate
comes before the unmodified application boot. Start with [`erts/emulator`][cterts]
and [`stdlib`][ctstdlib], then add [`kernel`][ctkernel] and [`compiler`][ctcompiler].
The current platform for this gate is Linux x86-64. macOS is next. ARM coverage
is still pending.

**Report a pass rate for each suite.** For each Bleam revision, OTP release and
platform, show `passed / (passed + failed)` as a count and percentage.
Show the stock result alongside it. List skips, missing cases and blocked suites
separately. If no case ran, mark the rate unavailable. Compare outcomes test by
test so equal percentages cannot hide different failures.

**Partly verified coverage.** The [existing comparison](../compat/otp/suites.py)
covers selected kernel suites. In the [recorded socket run][vmresults], all 251
outcomes matched stock, including 195 passes, 46 skips and 10 failures on each
side. The full weekly gate remains open.

## The test ladder

**Verified acceptance policy, final result unverified.** Keep the [routine checks][principles]
separate from release evidence. Compare the same unmodified bytecode, record pass,
failure, skip and missing coverage separately, and explain implementation-specific
tests. Turn each discrepancy into a small [regression](../compat/regressions)
and keep the stock comparison.

1. Require [485/485 AtomVM results][adr10] with no native trap. Run the VM cases
   with modules from both OTP 28 and 29. Compare at least 100,000 generated calls
   on the ten specified OTP libraries, including exception class and reason.
2. Meet the [weekly OTP Common Test gate](#weekly-otp-common-test-gate). Require
   matching outcomes across the four suite groups and account for missing coverage.
   Include native code, node interoperability, recovery, tracing and reload.
3. Run Elixir's own compiler, tools and suites, then the package checks in
   [M4](#now-04-elixir-sockets-and-the-application). Repeat the applicable speed,
   scaling and stability gates on the release candidate.
4. **Final gate.** Boot the [unmodified production Elixir and Phoenix application][adr2]
   from a clean build. Use the same revision, configuration, dependencies and
   Elixir release on Bleam and official OTP. Compare applications, registered names,
   the supervision tree and endpoint responses. The [weekly one-scheduler boot][operations]
   is an early check. For final acceptance, also run the application's own full
   suite and require the same result for each test. A failure on both sides stays
   visible. A stock pass that fails here blocks acceptance.

[snapshot]: https://github.com/dl-alexandre/bleam/tree/62603ddc7c4610a84148713406509331ddcef23a
[history]: https://github.com/dl-alexandre/bleam/blob/431ff2ea8be07e45fb1f072217f0e191181afe0a/docs/roadmap.md
[m3gate]: https://github.com/dl-alexandre/bleam/blob/431ff2ea8be07e45fb1f072217f0e191181afe0a/docs/roadmap.md#the-gate-of-03
[elixir]: https://github.com/dl-alexandre/bleam/blob/431ff2ea8be07e45fb1f072217f0e191181afe0a/docs/roadmap.md#now-04-elixir-sockets-and-the-application
[goals]: ../PROJECT-GOALS.md
[workloads]: ../PROJECT-GOALS.md#workloads-and-growth
[m4gate]: ../PROJECT-GOALS.md#gate-of-04
[conformance]: ../PROJECT-GOALS.md#conformance
[operations]: ../PROJECT-GOALS.md#operational-checks
[principles]: ../DESIGN-PRINCIPLES.md
[research]: research_procedure.md
[gaps]: blood_feasibility.md#the-gap-to-the-acceptance-test
[upgrade]: blood_upgrade_0_0_26.md#other-changes-and-open-findings
[models]: ../models/README.md
[inv]: invariants.md
[vmresults]: ../vm/README.md#earlier-milestone-results
[smp]: scheduler.md#several-cores
[jit]: ../vm/README.md#optional-jit
[stress]: ../compat/stress/README.md
[nightly]: nightly-performance.md
[adr1]: decisions/0001-beam-compatible-vm.md
[adr2]: decisions/0002-final-acceptance-test.md
[adr3]: decisions/0003-engine-boundary.md
[adr4]: decisions/0004-pure-runtime.md
[adr5]: decisions/0005-linear-messages.md
[adr10]: decisions/0010-atomvm-parity.md
[adr11]: decisions/0011-replace-the-runtime-of-erlang.md
[adr13]: decisions/0013-otp-boots-unchanged.md
[adr14]: decisions/0014-native-libraries.md
[adr15]: decisions/0015-ports-are-processes-with-drivers.md
[adr16]: decisions/0016-a-second-loop-for-sequential-code.md
[adr17]: decisions/0017-several-schedulers.md
[adr18]: decisions/0018-process-priorities.md
[lookup]: https://github.com/dl-alexandre/bleam/commit/8c297a345816b8af3fdaa37a15a23b8fd92df680
[buildmap]: https://github.com/dl-alexandre/bleam/commit/f185281254eef9749bb854bfef05999ffde2cc2e
[swap]: https://github.com/dl-alexandre/bleam/commit/a9021f4ae90f9acffdb57fa064fbc848beb53d1e
[monitor]: https://github.com/dl-alexandre/bleam/commit/a1d67b6270a24cccd5ef89e7d8564b8169d3a2eb
[equal]: https://github.com/dl-alexandre/bleam/commit/82a0e54057511b2852426c19b44388b3c1fe760d
[blood]: https://github.com/anomalyco/blood/tree/v0.0.26
[issue]: https://github.com/anomalyco/blood/issues/1428
[options]: https://github.com/anomalyco/blood/blob/v0.0.26/docs/compiler-workflow.md#L71-L82
[loops]: https://github.com/anomalyco/blood/blob/v0.0.26/compiler/llvm/loop_idioms.blood#L1-L8
[moves]: https://github.com/anomalyco/blood/blob/v0.0.26/compiler/link/own_sink.blood#L1-L8
[ownership]: https://github.com/anomalyco/blood/blob/v0.0.26/docs/guide/ownership.md#L10-L30
[effects]: https://github.com/anomalyco/blood/blob/v0.0.26/docs/guide/effects.md#L11-L23
[clock]: https://github.com/anomalyco/blood/blob/v0.0.26/std/sys.blood#L1-L23
[fs]: https://github.com/anomalyco/blood/blob/v0.0.26/std/sys/fs.blood
[verify]: https://github.com/anomalyco/blood/blob/v0.0.26/pkg/verify/README.md#L20-L34
[incremental]: https://github.com/anomalyco/blood/blob/v0.0.26/README.md#L17-L29
[hot]: https://github.com/anomalyco/blood/blob/v0.0.26/std/hot.blood#L1-L23
[otp]: https://github.com/erlang/otp/tree/OTP-29.1.2
[cterts]: https://github.com/erlang/otp/tree/OTP-29.1.2/erts/emulator/test
[ctstdlib]: https://github.com/erlang/otp/tree/OTP-29.1.2/lib/stdlib/test
[ctkernel]: https://github.com/erlang/otp/tree/OTP-29.1.2/lib/kernel/test
[ctcompiler]: https://github.com/erlang/otp/tree/OTP-29.1.2/lib/compiler/test
[asm]: https://github.com/erlang/otp/blob/OTP-29.1.2/lib/compiler/src/beam_asm.erl#L143-L250
[beamasm]: https://github.com/erlang/otp/blob/OTP-29.1.2/erts/emulator/beam/jit/beam_jit_main.cpp#L245-L296
[oldcode]: https://github.com/erlang/otp/blob/OTP-29.1.2/lib/kernel/src/code.erl#L217-L239
[supervisor]: https://github.com/erlang/otp/blob/OTP-29.1.2/lib/stdlib/src/supervisor.erl#L2260-L2283
[genop]: https://github.com/erlang/otp/blob/OTP-29.1.2/lib/compiler/src/genop.tab
[erlc]: https://github.com/erlang/otp/blob/OTP-29.1.2/erts/etc/common/erlc.c#L293-L321
[erlexec]: https://github.com/erlang/otp/blob/OTP-29.1.2/erts/etc/common/erlexec.c#L1131-L1238
[init]: https://github.com/erlang/otp/blob/OTP-29.1.2/erts/preloaded/src/init.erl#L1192-L1239
[nif]: https://github.com/erlang/otp/blob/OTP-29.1.2/erts/emulator/beam/erl_nif.h#L422-L443
[driver]: https://github.com/erlang/otp/blob/OTP-29.1.2/erts/emulator/beam/erl_driver.h#L264-L277
[resolve]: https://github.com/erlang/otp/blob/OTP-29.1.2/lib/kernel/src/inet_gethost_native.erl#L412-L421
[handshake]: https://github.com/erlang/otp/blob/OTP-29.1.2/lib/kernel/src/dist_util.erl#L202-L233
[fork]: https://github.com/twistingTwists/beam-blood/tree/08b5ceb4fbccaa12ec9d64173b51206b7c96cd0c
[forkdiff]: https://github.com/twistingTwists/beam-blood/compare/caf11754d5984d6eb9787cf6f58658f16614e9c6...08b5ceb4fbccaa12ec9d64173b51206b7c96cd0c
[retire]: https://github.com/twistingTwists/beam-blood/commit/4ac2c84140f4e14e8b2a081e624229dfb9eb064e
[trace]: https://github.com/twistingTwists/beam-blood/commit/3d35d707c2f8631315d49c3f090d46643fbf2266
[mail]: https://github.com/twistingTwists/beam-blood/commit/20e8038c6bd7646e95707b0f0d42b35e2c87965e
[crew]: https://github.com/twistingTwists/beam-blood/commit/ba554b157f1ad09ce2a0e9caa92b5a770a6e8daf
[mailreport]: https://github.com/twistingTwists/beam-blood/blob/08b5ceb4fbccaa12ec9d64173b51206b7c96cd0c/changelog/0.2.0.md
[generator]: https://github.com/twistingTwists/beam-blood/blob/bca02ae0376411b1d698f132859fdce8ad225832/scripts/beam-aot.ts#L1-L24
[aotbuild]: https://github.com/twistingTwists/beam-blood/blob/bca02ae0376411b1d698f132859fdce8ad225832/scripts/build-aot.ts
[aotexec]: https://github.com/twistingTwists/beam-blood/blob/bca02ae0376411b1d698f132859fdce8ad225832/vm/exec.blood#L1116-L1140
[aotreport]: https://github.com/twistingTwists/beam-blood/blob/08b5ceb4fbccaa12ec9d64173b51206b7c96cd0c/performance%20numbers.md
