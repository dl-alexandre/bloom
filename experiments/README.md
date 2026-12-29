# Experiments

The compiler is pinned at Blood 0.0.26. The original 0.0.22 outcomes remain the reference
for [the upgrade comparison](../docs/blood_upgrade_0_0_26.md). Each
directory holds the smallest program that shows one fact and an `expect` file that declares the outcome.

```sh
experiments/run.sh              # all of them, about 15 s; exits 1 on any difference
experiments/run.sh NAME...      # only these, with everything they printed
```

All numbers here were measured with `blood 0.0.22 (#609f4152, store vintage #97d9c993)` on a Mac14,3
(Apple silicon, 8 cores, 8 GB), macOS 27.2.1 (Darwin 27.2.0, arm64), Apple clang 21.0.0. That measurement run
covered macOS only. The experiments with a C host measure through macOS interfaces and are skipped elsewhere.

The table records the original outcomes. On Linux x86-64, 0.0.26 agreed with 37 of 38 runs.
It accepts `impl_param_in_trait_arg/refused.blood` and the executable exits 5. The previous
refusal ended in 0.0.24 with [#1399](https://github.com/anomalyco/blood/pull/1399).
The experiment still reports the difference. Ten platform-specific experiments were skipped.

## How to read a directory

| File | Meaning |
| --- | --- |
| `refused.blood` | The compiler must refuse it, with the code and line in `expect` |
| `accepted.blood` | It must build. Usually the nearest program that works |
| `library.blood`, `host.c` | A Blood static library and the C program that calls it |
| `expect` | `fact`, `refused CODE LINE`, `exit N`, `> exact output`, `has` / `not` text, `unlinked SYMBOL`, `only PLATFORM`, `alone` (run last, by itself) |

Output lines that start with `#` are measurements that vary. They are shown, not compared.

## The main result: a scheduler cannot lose a message

`lost_message/refused.blood` takes a message from the queue and then finds the budget spent:

```blood
while (try queue.pop_linear()).ok() is .Some(m) {
    if handled == budget { break }    // refused: linear_not_consumed, `m` is still here
```

`lost_message/accepted.blood` checks the budget first and compiles. `lost_message_affine` is the refused
program without the word `linear`: it compiles, and one of the two messages is gone without a trace.
The guarantee comes from `linear` alone. It covers every path the compiler can see. It does not cover
a trap, which is not a path (see the second half of this page).

## Language facts

Evidence is the directory of the same name. "Refused" gives the error code.

### Ownership and messages

| Experiment | Fact | Expected | Consequence for the runtime |
| --- | --- | --- | --- |
| `lost_message` | Taking a message and then stopping is refused | Refused `linear_not_consumed`; corrected: `sent 2, handled 1, still queued 1` | Messages must be `linear` |
| `lost_message_affine` | Without `linear` the same bug compiles | `sent 2, handled 1, still queued 0` | A plain struct is not protected |
| `lost_message_generic` | The refusal also holds for a generic message type | Refused `linear_not_consumed` | A generic runtime keeps it with `M: ?Discard` |
| `linear_dropped` | A linear value nobody consumes is refused | Refused `linear_not_consumed` | Same |
| `use_after_move` | A moved value cannot be used | Refused `use_after_move` | One owner at a time |
| `send_moves` | A sent message is gone from the sender, and nothing is copied | Refused `use_after_move`; 0 allocations | Sending is a move, whatever the size |
| `failed_send_returns` | A failed send returns the message, and the error cannot be ignored | Refused `linear_not_consumed` | A full mailbox cannot swallow a message |
| `shared_value` | A `Shared` value has many readers and no copy. It cannot be written. The last owner frees it | Refused `cannot_mutate_immutable_borrow`; 0 allocations to share | Large constant payloads can be shared |

### Effects and capabilities

| Experiment | Fact | Expected | Consequence for the runtime |
| --- | --- | --- | --- |
| `undeclared_effect` | A host service must be in `needs` | Refused `service_wiring` | Effects show in signatures |
| `unhandled_failure` | A typed failure must be handled or declared | Refused `unhandled_failure` | Engine failures cannot be forgotten |
| `no_caps_clock`, `no_caps_file` | With `caps: []` a package cannot provide a clock or files | Refused `service_wiring` | Time and I/O must come from outside |
| `caps_allow_needs` | `caps: []` still accepts a function that declares `needs { std.sys.Clock }` | Compiles | Check the `needs` rows too, not only the manifest |
| `caps_miss_perf_clock` | `std.perf.now_ns()` reads a clock with no `needs` and no capability. Blood means it so: `std.perf` is for what a program measures about itself | Compiles, exit 7 | "No clock" is this project's rule, checked by `scripts/purity.sh` and not by the compiler |

### What the type system does not offer

| Experiment | Fact | Expected | Consequence for the runtime |
| --- | --- | --- | --- |
| `no_trait_objects` | No trait objects | Refused `unsupported_type`; an enum works | A set of engines is an enum or a type parameter |
| `mixed_actor_table` | One vector cannot hold two actor types | Refused `type_mismatch` | One state type per runtime |
| `behaviour_table` | One vector can hold different functions over one state type | `5`, then `15` | Behaviours can vary if the state is uniform |
| `trait_generic_fails` | A trait cannot take its `fails` row as a parameter | Refused `syntax_error`; a `Result` works | Engines return `Result` |
| `impl_param_in_trait_arg` | An impl parameter found only in the trait's argument is refused, at the use and not at the declaration | Refused `unbound_impl_param` | The engine type carries the parameter. A library can ship the mistake unnoticed until it is used |
| `enum_payload_in_place` | An enum payload cannot be changed through a pattern | Refused `cannot_mutate_immutable_borrow` | Take it out, change it, put it back |
| `enum_field_order` | The compiler sorts the fields of a struct to save space, but not those of an enum | `enum 72 and 64, struct 56 and 56` for the same fields in two orders | Small fields of a message stand together |
| `match_move_result` | `match move` moves the payload out, but becomes a borrow as soon as one arm has a pattern inside a payload, like `.Ok(.Go)` | Refused `view_escapes`, once at the `match` and once at the arm, for one cause ([#1428](https://github.com/anomalyco/blood/issues/1428)); with plain arms it works, 2 allocations for 2 messages | Match the outer value first and the payload in a second `match` |

### Memory regions, code loading, parallel work

| Experiment | Fact | Expected | Consequence for the runtime |
| --- | --- | --- | --- |
| `arena_escapes_turn` | Arena memory cannot leave its block | Refused `region_escape_return` | No region per actor that outlives a turn |
| `arena_not_used_by_vec` | A `Vec` made in an arena block is on the heap. A slice is not | 1 and 0 allocations | An arena only helps scratch slices |
| `dlopen_without_ffi` | No `ffi` in the manifest, no `dlopen` | Refused `service_wiring` | The manifest shows who can load code |
| `dlopen_with_ffi`, `jit_with_ffi` | With `ffi` and `std.Unsafe`, a function found or written at run time can be called | `true`; exit 42 | Native loading is possible, but nothing checks the address or the signature |
| `nif_abi` | A C library written against OTP's own `erl_nif.h` loads unchanged and finds its `enif_*` functions in Blood. Three conditions: `ffi`, a static library under a C `main` (an executable drops its exports, and the library then fails to load), and a C half for `enif_make_tuple` and others with a variable number of arguments | `42`, a tuple, a raised `badarg` | NIFs are possible. The VM must be a library, which is also what containing traps needs |
| `address_is_not_a_function` | An address cannot become a `fn` value | Refused `type_mismatch` | Loaded code cannot go into a `behaviour_table` directly |
| `continuations_private` | The primitives that park a task are closed to users | Refused `unbound_name` | No stack switching: an actor keeps its state between turns as a value |
| `pool_workers_share_ids` | Safe code can share atomics between pool workers | `500500` | Workers can claim actor ids without a lock |
| `worker_cannot_touch_table` | Two workers cannot both have the actor table to write to | Refused `worker_violation`; works with a `Mutex` per actor | Parallel turns cost a lock per actor |
| `cores_share_a_program` | All cores can read one program without a lock while each writes to its own state, and a core that changes the program is refused. Between two rounds messages can change cores and the program can change | Refused `cannot_mutate_immutable_borrow`; corrected: `108 instructions, 2 names, sums 1188 and 1089` | One scheduler per core, with one program for all (ADR [12](../docs/decisions/0012-one-scheduler-per-core.md)) |
| `claim_is_not_ownership` | Winning an atomic claim gives no right to write | Refused `cannot_mutate_immutable_borrow` | Lock-free work stealing over a shared table is not expressible in safe code |

### Traps

| Experiment | Fact | Expected | Consequence for the runtime |
| --- | --- | --- | --- |
| `trap_overflow`, `trap_division`, `trap_index` | Each traps, ends the process and skips `defer` | Exit 101 with `integer_overflow`, `division_by_zero`, `bounds_check` | An actor's bug ends the whole executable |
| `checked_operations` | Each can be seen first: `checked_add`, `checked_div`, `get_view` | `overflow 7, division 8, index 9, wrapped 1` | An engine turns them into typed failures |
| `stack_exhaustion` | Not a trap but signal 11, and `defer` is skipped | Exit 139 | Recursion needs a depth limit of its own |
| `trap_in_pool_task` | A trap in a pool task ends the executable. `join` never returns | Exit 101 | A pool is not a boundary |
| `containment_needs_library` | The trap record is not linked into an executable | Link fails on `blood_last_trap_code` | Containment needs a C host and a static library |
| `library_limits` | An export contains a trap, also one from a pool task. Stack exhaustion kills the host | Code 2 twice, then signal 11 | Even a library host needs the depth limit |

## Memory lost to contained traps

A C host calls an exported step in a loop. The boundary around the export catches the trap by jumping
out. Nothing the interrupted frames owned is dropped. The question was where about 11 KB of resident
memory per trap came from when the frame owned an 8 KB vector.

**Answer: it is the buffer itself, one block per trap, and nothing else.** The compiler and the runtime
keep nothing per trap. The rest is the system allocator rounding that block up.

**So the total belongs to the platform.** Blood loses 8,200 B everywhere. macOS makes 10,964 B of
resident memory out of it. A separate measurement on Linux x86_64, with the same release and `mallinfo2`,
found 8,208 B in use per trap: glibc adds an 8 B header and rounds up to 16. It is not part of this
folder, whose counting is written for macOS.

| Part of the 10,964 B per trap on macOS | Bytes | Evidence |
| --- | --- | --- |
| The vector's 8192 B | 8192 | `leak_attribution`: 1 block per trap |
| Blood's guard bytes on each block | 8 | It asks `malloc` for 8200 |
| `malloc` size class | 2040 | `malloc_size` and the zone statistics both say 10,240 |
| Gaps and tables inside `malloc` | 724 | The control: a C host that loses `malloc(8200)`, with no Blood and no trap, also grows by 10,964 B per block |
| Bookkeeping per trap | 0 | A trap whose frame owns nothing: 0 blocks and 0 B resident over 200,000 traps |

### How it was measured

`measure.h` replaces `malloc`, `free`, `mmap` and their relatives in the host program. Blood is linked
into that program, so every request it makes is counted. Resident size is measured in a separate
process with the counting off. Each case runs n steps and then 3n more. Both rates agreed.

Two statistics mislead here:

- **The system's malloc statistics miss small blocks.** By its source, the runtime serves vectors of up
  to 56 B from slabs it maps itself. The 24 B case shows it: nothing from `malloc`, 33 B mapped. Larger
  ones go to `malloc`, and there the statistics agree with the count.
- **`std.perf.heap_allocs()` hides the loss.** The boundary sets it back after a trap, so it shows 0
  allocations per lost buffer. `std.perf.heap_bytes()` is not set back.

### Rates

Per step, from `leak_attribution`. Resident is the rate over the last 3n steps.

| Cause | Steps counted | Blocks | Requested B | Set aside B | Resident B |
| --- | --- | --- | --- | --- | --- |
| Typed failure, 8 KB buffer | 4,000 | 0 | 0 | 0 | 0 |
| Typed failure, 64 KB buffer | 1,000 | 0 | 0 | 0 | 0 |
| Trap, frame owns nothing | 200,000 | 0 | 0 | 0 | 0 |
| Trap, frame owns 24 B | 252,000 | 1 in a slab | 32 | 33 mapped | 33 |
| Trap, frame owns 64 B | 200,000 | 1 | 72 | 80 | 81 |
| Trap, frame owns 1 KB | 40,000 | 1 | 1,032 | 1,280 | 1,371 |
| Trap, frame owns 8 KB | 8,000 | 1 | 8,200 | 10,240 | 10,964 |
| Trap, frame owns 64 KB | 1,000 | 1 | 65,544 | 81,920 | 82,248 |
| Trap, frame owns two of 8 KB | 4,000 | 2 | 16,400 | 20,480 | 21,927 |
| Trap, 8 KB buffer already used for the last time | 8,000 | 0 | 0 | 0 | 0 |
| Trap, 8 KB from an arena | 8,000 | 0 | 0 | 0 | 0 |

The last two rows matter. A buffer is freed after its last use, not at the end of the block, so moving a
line can create or remove a leak. Arena memory is taken back by the boundary.

### Buffers outside the frame

`leak_outside_frame`, 100 and 1000 traps, same rates:

| The 8 KB buffer is behind a `std.hot` handle, and at the trap | Handles the host could free | Lost per trap |
| --- | --- | --- |
| the handle was closed | all | 0 |
| the handle was open | none | 2 blocks, 8,296 B (8,200 buffer, 96 cell) |
| the handle was open, then refilled with `try_box_put` | all | 1 block, 8,200 B |

Opening a handle moves its value into the frame, so a trap takes it like any other local. The handle
also stays taken: there are 65,536 slots, and losing them one by one ended at 65,535.

### A trap in the middle of a transfer

`torn_transfer` takes a message from one mailbox and traps before putting it in the other. The rule "a
transfer keeps the number of messages" is broken, and the way it shows depends on who owns the mailboxes:

| Mailboxes | Trapped call | Next call | Lost |
| --- | --- | --- | --- |
| In memory the host owns | answer 0, trap 2, 9 of 10 messages | **answer 1, trap 0, 9 messages** | The message: 2 blocks, 1,128 B, and no name for it left |
| Same, with a note of the message under way | answer 0, trap 2, 9 messages | answer 2: refuses | Nothing. The host put the message back: 10 messages, 0 B |
| In one value behind one handle | trap 2 | the handle is taken | Everything: all 10 messages, 13 blocks, 10,936 B |

The first row is the one to remember. The call returned, the next call succeeded and reported no trap,
and a message was missing. **That a call returned after a trap says nothing about the state.** The trap
record is cleared by the next call that returns normally, so the host must read it after every call.
The state is known to be whole only if it was written down before the change, as in the second row.

A runtime kept behind one handle fails closed, but one trap in one actor then loses every actor.

### What a trap strands besides memory

From `stranded_resources`:

| Held at the trap | Afterwards |
| --- | --- |
| A share of a `Shared` value | The count never comes down: 1 owner became 4 after 3 traps. The value was still live after its real owner let go (2 blocks, 1,064 B) |
| A `Mutex` | Poisoned: the next use traps with code 5 (`requires_violation`) |
| A file descriptor | Stays open: 5 traps, 5 descriptors, until the host closes them by number. It is a `linear` value, and the compiler had accepted that every path closes it |

`clean_termination` is the contrast. An actor that failed by value on every second message, with buffers
in hand, was then ended with messages still in its mailbox. After 100, 1,000 and 10,000 messages, 0
blocks and 0 B were left.

### Never reclaimed after a trap

While the process lives, neither the boundary nor any safe Blood call used here gave these back:

1. Every heap block owned by an interrupted frame, including a value taken out of a handle.
2. Every share held by such a frame, and so the shared value itself.
3. Every file descriptor held by such a frame, unless the host knows its number and closes it.
4. A lock that was held, and the use of what it guards.

These are recovered: arena memory, buffers whose handle was closed, and a taken handle once it is
refilled (the slot and its 96 B cell, not the old value).

## Cost of the boundary

`containment_cost`: each figure is the best of 15 runs, and the range covers 4 such measurements. The
host was shared, with a load of about 7 on 8 cores during three of them. Only the order (boundary dearer
than none, trap dearer than ten calls) is checked by the runner.

| Call from C | ns |
| --- | --- |
| An export that cannot trap. The compiler gives it no boundary | 2.0 to 2.1 |
| An export that can trap and does not | 6.5 to 6.7 |
| A typed failure, handled behind the boundary | 38 to 39 |
| A contained trap | 146 to 159 |

So the boundary costs about 4.5 ns per call, which includes the division the second export does, and a
contained trap about 150 ns. The frames were shallow and owned nothing.
