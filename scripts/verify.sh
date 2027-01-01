#!/bin/sh
# Everything that can say no, in parallel where the parts do not depend on each other.
#
#   scripts/verify.sh                about three minutes; needs OTP 29 and Elixir on PATH, and
#                                    compat/atomvm/setup.sh to have run once
#   OTHER_OTP=DIR scripts/verify.sh  also with the modules of the OTP 28 in DIR, where its `erl` is
#   SKIP_BEAM=1 scripts/verify.sh    without what needs them
#   ONE_BY_ONE=1 scripts/verify.sh   one part after another, for a computer that is used for something else as well
# In braces, so that the shell reads all of it before it starts. Otherwise a change to this file while it runs can end it early.
{
set -u
cd "$(dirname "$0")/.."
scripts/gate.py && scripts/test-commits.sh && scripts/test-fast-push.py && scripts/test-gate.sh || exit 1
base=${BLEAM_BASE-${BLOOM_BASE-}}
if [ -n "$base" ]; then scripts/check-commits.py "$base..HEAD" || exit 1; fi
out=$(mktemp -d "${TMPDIR:-/tmp}/verify.XXXXXX")
trap 'rm -rf "$out"' EXIT
status=0

# Runs one named check in the background and keeps what it says. A check must not set `name`.
start() { name=$1; shift; ( "$@" > "$out/$name.log" 2>&1; echo $? > "$out/$name.status" ) & [ -z "${ONE_BY_ONE:-}" ] || wait; }
finish() {
  wait
  for name in "$@"; do
    code=$(cat "$out/$name.status" 2>/dev/null || echo 1)
    if [ "$code" = 0 ]; then
      if [ "$name" = vm ]; then sed 's/^/ok      vm: /' "$out/$name.log"; else echo "ok      $name: $(tail -1 "$out/$name.log")"; fi
    else status=1; echo "FAILED  $name"; grep -A 20 '^FAILED' "$out/$name.log" || tail -40 "$out/$name.log"; fi
  done
}

examples() {
  for dir in examples/*/; do
    scripts/blood --db "$out/examples.db" run "examples.$(basename "$dir").main" | diff "$dir/expected.txt" - || return 1
  done
  echo "examples print what they should"
}

# The restart rule of the installed OTP must decide as models/intensity_tests.blood says it does.
intensity() {
  said=$(escript models/otp_intensity.escript) || return 1
  echo "$said"
  grep -q "${said##* }" models/intensity_tests.blood
}

# First alone: it fills the compiler's caches for the rest.
start check scripts/blood check
finish check
[ $status = 0 ] || exit 1

# The compiler's store takes one writer at a time: a second one can fail with "superseded by a newer
# owner". So of the parts that run together only `test` uses the store of this directory.
# The models take seconds, but on a busy computer more than the 30 that a test has by default.
start test scripts/blood test --timeout=180
start examples examples
start purity scripts/purity.sh
start packaging compat/otp/package.sh
start experiments experiments/run.sh
if [ -z "${SKIP_BEAM:-}" ]; then
  start beam beam/check.sh
  start intensity intensity
  start peer python3 -B compat/otp/test_suites.py
fi
finish test examples purity packaging experiments
if [ -z "${SKIP_BEAM:-}" ]; then
  finish beam intensity peer
  # Apart from the others, because it keeps every core busy.
  start vm vm/check.sh
  finish vm
fi

start release scripts/blood test --engine native --release --timeout=180
start mutants python3 scripts/mutate.py
finish release mutants
exit $status
}
