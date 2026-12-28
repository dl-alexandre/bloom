#!/bin/sh
# pairs.sh 29 BEFORE AFTER     Run the same module everywhere and compare all output.
# COUNT and FROM select a reproducible part of the stream. Both VMs use absolute paths.
set -e
. "$(dirname "$0")/env.sh"
otp "$1"
export COUNT=${COUNT:-200000}
dir=$(mktemp -d "$WORK/pairs.XXXXXX")
trap 'rm -rf "$dir"' EXIT
"$OTPBIN/erlc" -o "$dir" "$HERE/tm_pairs.erl"
"$OTPBIN/erl" -noshell -pa "$dir" -s tm_pairs start -s erlang halt >"$dir/out"
tr -d '\r' <"$dir/out" >"$dir/stock"
test "$(wc -l <"$dir/stock")" -eq "$COUNT"
run() {
    "$1" -pa "$dir" $PA --otp "$REL" "$VSN" tm_pairs "$2" >"$dir/raw"
    tail -1 "$dir/raw" | grep -qx 'result ok'
    sed '$d' "$dir/raw" >"$dir/$3"
}
for BLOOM_JIT in off on check; do
    export BLOOM_JIT
    run "$3" start new
    cmp "$dir/stock" "$dir/new"
    run "$2" reductions before
    run "$3" reductions after
    test "$(wc -l <"$dir/before")" -eq 6000
    cmp "$dir/before" "$dir/after"
    echo "$BLOOM_JIT matched $COUNT pairs and 6000 reduction counts"
done
