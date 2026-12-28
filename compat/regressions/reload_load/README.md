# Reload under load

Run from a scratch copy of this directory on Linux with 4 KiB pages. Use the
same OTP installation to compile and run. Repeat the build for each release.

```sh
erlc reload_load.erl
erl +S 2 -noshell -eval 'ok=reload_load:build(), halt().'
erl +S 8 -noshell -kernel logger_level none -eval 'reload_load:run(500,8), halt().'
export ROOTDIR="$(erl +S 2 -noshell -eval 'io:put_chars(code:root_dir()),halt().')"
export BINDIR="$(echo "$ROOTDIR"/erts-*/bin)" EMU=beam PROGNAME=erl
BLOOM_SCHEDULERS=8 BLOOM_JIT=off "$VM" -- -root "$ROOTDIR" -bindir "$BINDIR" \
  -progname erl -- -home "$HOME" -- -noshell -kernel logger_level none -pa "$PWD" \
  -eval 'reload_load:run(500,8), halt().'
```

The first argument is replacements per writer, the second the expected online
scheduler count. For the default Bloom count unset BLOOM_SCHEDULERS. Use a
process timeout and a memory cap. The reduced sanitizer run uses 50 per writer.

Two monitored writers each replace one module. One version has a successful
initializer. Every tenth iteration also tries a refused initializer, every
twentieth holds an old frame through soft purge and every twenty-fifth deletes,
purges and restores the current version. Callers are bound across the schedulers.
Each round drains all replies before the next version change, so no caller can
observe a third generation. Final checks cover both exported and saved calls.

The passed tuple contains replacement count, schedulers, callers, initial and
final resident bytes and per-module results. The five counters per module give
public/saved pairs, saved calls entirely inside the soft-purge request window,
badfun outcomes, soft-purge refusals and delete/restore cycles. Two atomic
reads around the saved call must both see phase 2. The writer sets 2 immediately
before code:soft_purge/1 and clears it on return. This measures API overlap,
including scheduling delays. It cannot establish a wait inside the VM.

To require 56 online schedulers in a CPU-quota scope, pass +S 56:56 to
stock and use run(500,56). With +S 56 alone the online count can be lower.
To check the actual default on stock, omit +S and use
reload_load:run(500,erlang:system_info(schedulers_online)).
