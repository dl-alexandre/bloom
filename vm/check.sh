#!/bin/sh
# Runs unmodified .beam files on this project's VM and compares with OTP. About five minutes, and longer with two releases.
#
#   vm/check.sh      needs `erl` of OTP 28 or 29 and `elixir` on PATH, and compat/atomvm/setup.sh to have run once
#
# With OTHER_OTP=/path/to/bin of the other release everything is done with the modules of both. With ONE_BY_ONE=1 one part runs after another: that
# takes longer, but the computer can be used for something else, and nothing is late because all others run beside it.
# In braces, so that the shell reads all of it before it starts. Otherwise a change to this file while it runs can end it early.
{
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/vm-check.XXXXXX")
trap 'rm -rf "$work"' EXIT
export ERL_CRASH_DUMP=/dev/null
# Supply the stock build decision to every boot path without changing either installation.
if [ "$(uname -s)" = Linux ]; then
  python3 "$root/compat/otp/oracle.py" "$work/primary"
  if [ -n "${OTHER_OTP:-}" ]; then
    PATH=$OTHER_OTP:$PATH python3 "$root/compat/otp/oracle.py" "$work/other"
    if [ -d "$work/other" ]; then OTHER_OTP=$work/other/bin; fi
  fi
  if [ -d "$work/primary" ]; then PATH=$work/primary/bin:$PATH; fi
  unset SCTP_OTP
fi
(cd "$root" && scripts/blood --db "$work/db" build vm.cli.main -o "$work/vm" > "$work/build.log" 2>&1) || { cat "$work/build.log" >&2; exit 1; }
export VM="$work/vm"

# Every module of an installation is translated.
load() { "$VM" --damage 1 0 "$@" && echo "$# modules"; }

jobs=
run() { name=$1; shift; jobs="$jobs $name"; ( if "$@" > "$work/$name.log" 2>&1; then echo 0; else echo 1; fi > "$work/$name.status" ) & [ -z "${ONE_BY_ONE:-}" ] || wait; }
finish() {
  wait
  for name in $jobs; do
    if [ "$(cat "$work/$name.status")" = 0 ]; then echo "$name: $(tail -1 "$work/$name.log")"; else status=1; echo "FAILED $name"; tail -20 "$work/$name.log"; fi
  done
  jobs=
}
damaged="test_bs.erl test_map.erl test_binary_match.erl test_funs0.erl floatmath.erl"

# Stock can print startup warnings before answering these setup queries.
otp_info() {
  answer=$(erl -noshell -eval "io:put_chars($1), halt().") || return 1
  printf '%s\n' "$answer" | tail -n 1
}

status=0
usual=$PATH
export PATH
for bin in "" ${OTHER_OTP:-}; do
  PATH=${bin:+$bin:}$usual
  release=$(otp_info 'erlang:system_info(otp_release)')
  library=$(otp_info 'code:lib_dir()')
  run "tests-$release" "$root/compat/atomvm/run.py"
  run "tests-collecting-$release" env HEAP=0 "$root/compat/atomvm/run.py"
  run "load-$release" load "$library"/*/ebin/*.beam
  run "calls-$release" "$root/compat/otp/compare.py" one two three operators text terms specifications
  run "regressions-$release" env OTHER_OTP= "$root/compat/regressions/run.py"
  run "inside-$release" "$root/compat/inside/run.py"
  run "literals-$release" "$root/compat/literals/run.py"
  run "far-fun-$release" python3 "$root/compat/jit/far_fun.py"
  run "terms-$release" env WORK="$work/terms" "$root/bench/vm/terms/fuzz.sh" "$(dirname "$(command -v erl)")" 1 4000 "$VM"
  run "library-$release" "$root/compat/otp/compare.py" lists maps string binary trees small rand more
  run "functions-$release" "$root/compat/otp/functions.py"
  run "expressions-$release" "$root/compat/otp/regex.py" --vm "$VM" --count 100000 --jobs 2
  run "calls-collecting-$release" env HEAP=0 "$root/compat/otp/compare.py" random binaries
  run "steps-$release" "$root/compat/otp/compare.py" tables streams disk cells packets expressions ram mistakes traces
  run "steps-collecting-$release" env HEAP=0 FEWER=10 "$root/compat/otp/compare.py" tables streams disk cells packets expressions ram mistakes traces
  run "steps-short-turns-$release" env BUDGET=7 FEWER=10 "$root/compat/otp/compare.py" tables streams disk cells packets expressions ram mistakes traces
done
finish

# OTP itself: programs that `erl` starts, and AtomVM's library tests on OTP's own libraries.
for bin in "" ${OTHER_OTP:-}; do
  PATH=${bin:+$bin:}$usual
  release=$(otp_info 'erlang:system_info(otp_release)')
  run "otp-$release" "$root/compat/otp/boot.py"
  run "halting-$release" python3 "$root/compat/otp/part/run.py"
  run "idle-port-halt-$release" "$root/compat/otp/idle_port_halt.py" 1 8
  # erlexec appends these after the single-scheduler default in init_exit.py.
  for n in 1 8; do
    run "init-exit-$release-$n" env ERL_ZFLAGS="+S $n:$n" python3 "$root/compat/otp/init_exit.py"
  done
  run "native-$release" "$root/compat/otp/compare.py" native drivers programs secrets encodings down_order notices
  run "native-collecting-$release" env HEAP=0 ROOM=60 FEWER=10 "$root/compat/otp/compare.py" native drivers programs secrets encodings down_order notices
  run "native-short-turns-$release" env BUDGET=7 FEWER=10 "$root/compat/otp/compare.py" native drivers programs secrets encodings down_order notices
  run "otp-compiler-$release" "$root/compat/otp/compile.py"
  run "otp-tests-$release" env LIBRARIES=otp "$root/compat/atomvm/run.py"
  run "otp-tests-short-turns-$release" env LIBRARIES=otp BUDGET=7 "$root/compat/atomvm/run.py"
  run "otp-tests-collecting-$release" env LIBRARIES=otp HEAP=0 "$root/compat/atomvm/run.py"
done
finish
PATH=$usual
run library-collecting env HEAP=0 FEWER=10 "$root/compat/otp/compare.py" lists maps string binary trees small rand more
run load-elixir load "$(dirname "$(elixir -e 'IO.write(:code.lib_dir(:elixir))')")"/*/ebin/*.beam
mkdir "$work/beams"
(cd "$root/.cache/atomvm/src/tests/erlang_tests" && erlc -DAVM_DISABLE_JIT -o "$work/beams" $damaged)
for seed in 1 2 3; do run "damage-$seed" "$VM" --damage $seed 1500 "$work"/beams/*.beam; done
finish

# Apart from the others, and from each other: here programs wait some milliseconds for each other, and on a busy computer that is too short.
for bin in "" ${OTHER_OTP:-}; do
  PATH=${bin:+$bin:}$usual
  release=$(otp_info 'erlang:system_info(otp_release)')
  run "sockets-$release" "$root/compat/otp/compare.py" sockets
  if [ "$(uname -s)" = Linux ]; then run "interfaces-$release" "$root/compat/otp/interfaces.py"; fi
  run "secure-$release" "$root/compat/otp/secure.py"
  run "sockets-collecting-$release" env HEAP=0 FEWER=10 "$root/compat/otp/compare.py" sockets
  run "sockets-short-turns-$release" env BUDGET=7 FEWER=10 "$root/compat/otp/compare.py" sockets
  run "bare-sockets-$release" "$root/compat/otp/compare.py" bare_sockets
  run "bare-sockets-collecting-$release" env HEAP=0 FEWER=10 "$root/compat/otp/compare.py" bare_sockets
  run "bare-sockets-short-turns-$release" env BUDGET=7 FEWER=10 "$root/compat/otp/compare.py" bare_sockets
done
finish
for bin in "" ${OTHER_OTP:-}; do
  PATH=${bin:+$bin:}$usual
  release=$(otp_info 'erlang:system_info(otp_release)')
  run "processes-$release" "$root/compat/otp/compare.py" cases random binaries
  run "short-turns-$release" env BUDGET=7 "$root/compat/otp/compare.py" cases random
done
finish
exit $status
}
