#!/bin/sh
# I1, I3, I7, I9. Load the same library on both sides. A missing wake-up
# cannot be hidden by polling: the receiver sleeps until the worker sends.
set -eu
vm=$(realpath "$1")
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$(erl -noshell -eval 'io:put_chars(code:root_dir()), halt().')
"$here/../../../scripts/otp.sh" "$root" "$vm" "$work/own"
cd "$work"
unset ERL_FLAGS ERL_AFLAGS ERL_ZFLAGS
how="-shared -fPIC"
if [ "$(uname -s)" = Darwin ]; then how="-bundle -undefined dynamic_lookup"; fi
cc -O2 $how -I"$root/usr/include" -o handoff.so "$here/handoff.c"
erlc +deterministic "$here/handoff.erl" "$here/observe.erl" "$here/transfer.erl" "$here/rows.erl"
for s in 1 2 4 8; do
    for side in "$root" "$work/own"; do
        if [ "$side" = "$root" ]; then echo "OTP +S $s"; else echo "VM +S $s"; fi
        "$side/bin/erl" +S "$s:$s" -noshell -pa . -eval 'handoff:start(),handoff:kill(),halt().' > answer
        "$side/bin/erl" +S "$s:$s" -noshell -pa . -eval 'observe:start(),halt().' >> answer
        if [ "$side" = "$root" ]; then cp answer stock; else diff stock answer; fi
        status=0
        "$side/bin/erl" +S "$s:$s" -noshell -pa . -s handoff stop || status=$?
        test "$status" = 17
    done
    echo "handoff and halt agree at +S $s"
done
for flags in "" "+sbwt none +sbwtdcpu none +sbwtdio none +swt very_high" "+sbwt very_long +swt very_low"; do
    for side in "$root" "$work/own"; do
        "$side/bin/erl" +S 1:1 $flags -noshell -pa . -eval 'transfer:start(),halt().' > answer
        if [ "$side" = "$root" ]; then cp answer stock; else diff stock answer; fi
    done
    echo "transfer agrees at +S 1 $flags"
done
for side in "$root" "$work/own"; do
    "$side/bin/erl" +S 1:1 -noshell -pa . -eval 'rows:start(),halt().' > answer
    if [ "$side" = "$root" ]; then cp answer stock; else diff stock answer; fi
done
echo "tables read while a worker changes them"
