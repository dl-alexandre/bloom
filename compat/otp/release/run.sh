#!/bin/bash
# Linux. Pass an absolute VM path. Use the OTP on PATH for headers and modules.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$here/../../../vm/nif"
sources=()
for f in *.c; do
    case "$f" in seat.c|files.c|schedulers.c) ;; *) sources+=("$f");; esac
done
cc -I. -O1 "$here/jobs.c" "${sources[@]}" -Wl,--wrap=ask4 -lm -ldl -pthread -o "$work/jobs"
for test in halt stop registered cancel; do
    echo "$test"
    "$work/jobs" "$test"
done
cd "$work"
root=$(erl -noshell -eval 'io:format("~n~s~n", [code:root_dir()]), halt().' | tail -1)
cc -O1 -fPIC -shared -I"$root/usr/include" "$here/ending.c" -o ending.so
erlc "$here/ending.erl"
for test in destructor failed_load; do
    echo "$test"
    "$1" -- -root "$root" -bindir "$root"/erts-*/bin -progname erl -- -home "$HOME" -- -noshell -pa . -s ending "$test" -s init stop > "$test.log"
    cat "$test.log"
done
test "$(grep '^monitor ' destructor.log)" = "monitor 1"
test "$(grep -Ex 'made|released' failed_load.log)" = "$(printf 'made\nreleased')"
