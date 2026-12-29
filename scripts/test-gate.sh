#!/bin/sh
# None of these probes should reach a build or start a VM.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/gate.XXXXXX")
trap 'rm -rf "$work"' EXIT
for name in dirname python3; do ln -s "$(command -v "$name")" "$work/$name"; done
unset BLOOM_JIT BLOOM_EXPERIMENT
refuse() {
    if PATH="$work" "$@" >"$work/out" 2>"$work/err" ||
       [ -s "$work/out" ] || ! grep -q "BLOOM_EXPERIMENT" "$work/err"; then
        echo "missing gate in $*" >&2
        exit 1
    fi
}

for run in bench/run.sh bench/vm/*.py bench/vm/terms/*.py bench/vm/terms/*.sh vm/check.sh; do
    case $run in */env.sh) continue;; esac
    BLOOM_JIT=on refuse "$run"
done
BLOOM_JIT=on refuse python3 bench/run.py
for mode in on check eager yes OFF ""; do
    BLOOM_JIT="$mode" refuse scripts/gate.py
done
scripts/gate.py >"$work/out"
BLOOM_JIT=off scripts/gate.py >>"$work/out"
test ! -s "$work/out"
BLOOM_JIT=on BLOOM_EXPERIMENT=trial scripts/gate.py >"$work/out"
grep -q 'EXPERIMENT trial' "$work/out"
BLOOM_JIT=check BLOOM_EXPERIMENT=trial bench/vm/jit.py --help >"$work/out"
grep -q 'EXPERIMENT trial' "$work/out"
echo 'gate checks passed'
