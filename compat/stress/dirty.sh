#!/bin/sh
# Runs dirty.erl on the erl on PATH and on the VM given, with 2, 4 and 16 schedulers, and compares.
set -e
vm=$(realpath "$1"); here=$(cd "$(dirname "$0")" && pwd); work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; cd "$work"
root=$(erl -noshell -eval 'io:put_chars(code:root_dir()), halt().')
[ "$(uname -s)" = Darwin ] && how="-bundle -undefined dynamic_lookup" || how="-shared -fPIC"
cc -O1 $how -I"$root/usr/include" -o dirty.so "$here/dirty.c"; erlc "$here/dirty.erl"; export DIRTY="$work/dirty"
mkdir bin; ln -s "$root"/erts-*/bin/* bin/; rm bin/beam.smp; ln -s "$vm" bin/beam.smp
erl +S 2:2 -noshell -pa . -eval 'dirty:start(), halt().' > otp
for n in 2 4 16; do ROOTDIR=$root BINDIR=$work/bin EMU=beam PROGNAME=erl bin/erlexec +S $n:$n -noshell -pa . -eval 'dirty:start(), halt().' > own; diff otp own; done
echo "the same with 2, 4 and 16 schedulers"
