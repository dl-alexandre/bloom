#!/bin/sh
# Linux, I1 and I3. Reserve shared tables only after allowing for the
# schedulers themselves. Exercise both the installed VM and the direct CLI.
set -eu
vm=$(realpath "$1")
here=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$(erl -noshell -eval 'io:put_chars(code:root_dir()), halt().')
"$here/scripts/otp.sh" "$root" "$vm" "$work/own"
unset ERL_FLAGS ERL_AFLAGS ERL_ZFLAGS
for s in 2 4 8 16; do
    check="$s=erlang:system_info(schedulers), io:format(\"~p~n\",[{erlang:system_info(process_limit),erlang:system_info(ets_limit)}]), halt()."
    (ulimit -v 4194304; erl +S "$s:$s" -noshell -eval "$check") > "$work/stock"
    for limit in 4194304 8388608; do
        (ulimit -v "$limit"; "$work/own/bin/erl" +S "$s:$s" -noshell -eval "$check") > "$work/answer"
        diff "$work/stock" "$work/answer"
    done
done
# +P and +e below the physical ceilings survive the reduction.
(ulimit -v 4194304; "$work/own/bin/erl" +S 4 +P 32768 +e 16384 -noshell -eval '
    32768 = erlang:system_info(process_limit), 16384 = erlang:system_info(ets_limit), halt().')
status=0
(ulimit -v 524288; "$vm" --schedulers 2 no_module) 2>"$work/error" || status=$?
test "$status" = 2
grep -q 'insufficient address space' "$work/error"
echo 'Shared tables fit at 4 and 8 GiB and too little room is diagnosed'
