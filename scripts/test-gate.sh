#!/bin/sh
# None of these probes should reach a build or start a VM.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/gate.XXXXXX")
trap 'rm -rf "$work"' EXIT
for name in dirname python3; do ln -s "$(command -v "$name")" "$work/$name"; done
unset BLEAM_JIT BLEAM_EXPERIMENT BLOOM_JIT BLOOM_EXPERIMENT
refuse() {
    if PATH="$work" "$@" >"$work/out" 2>"$work/err" ||
       [ -s "$work/out" ] || ! grep -q "BLEAM_EXPERIMENT" "$work/err"; then
        echo "missing gate in $*" >&2
        exit 1
    fi
}

for run in bench/run.sh bench/vm/*.py bench/vm/terms/*.py bench/vm/terms/*.sh vm/check.sh; do
    case $run in */env.sh) continue;; esac
    BLEAM_JIT=on refuse "$run"
done
BLEAM_JIT=on refuse python3 bench/run.py
# One release of legacy settings. An explicit new value wins, even if empty.
BLOOM_JIT=on refuse scripts/gate.py
BLOOM_JIT=off BLEAM_JIT=on refuse scripts/gate.py
BLOOM_JIT=on BLEAM_JIT=off scripts/gate.py
BLOOM_JIT=on BLOOM_EXPERIMENT=old BLEAM_EXPERIMENT= refuse scripts/gate.py
BLOOM_JIT=on BLOOM_EXPERIMENT=old scripts/gate.py | grep -qx '# EXPERIMENT old'
for mode in on check eager yes OFF ""; do
    BLEAM_JIT="$mode" refuse scripts/gate.py
done
scripts/gate.py >"$work/out"
BLEAM_JIT=off scripts/gate.py >>"$work/out"
test ! -s "$work/out"
BLEAM_JIT=on BLEAM_EXPERIMENT=trial scripts/gate.py >"$work/out"
grep -q 'EXPERIMENT trial' "$work/out"
BLEAM_JIT=check BLEAM_EXPERIMENT=trial bench/vm/jit.py --help >"$work/out"
grep -q 'EXPERIMENT trial' "$work/out"

# Exercise the timed shell entry without starting OTP or any Python interpreter.
terms=$PWD/bench/vm/terms
mkdir "$work/shell"
ln -s "$(command -v dirname)" "$work/shell/dirname"
compile_guard() {
    PATH="$work/shell" /bin/sh -c '. "$1/env.sh"' "$terms/compile.sh" "$terms"
}
compile_guard
BLOOM_JIT=on BLOOM_EXPERIMENT=old compile_guard 2>"$work/err"
grep -qx '# EXPERIMENT old' "$work/err"
BLOOM_JIT=on BLEAM_JIT=off compile_guard
BLEAM_JIT=on BLEAM_EXPERIMENT=trial compile_guard >"$work/out" 2>"$work/err"
test ! -s "$work/out"
grep -qx '# EXPERIMENT trial' "$work/err"
for label in '' '.bad' 'two words'; do
    if BLEAM_JIT=on BLEAM_EXPERIMENT="$label" compile_guard 2>"$work/err"; then exit 1; fi
    grep -q BLEAM_EXPERIMENT "$work/err"
done

# Saved measurements keep their original provenance in all three outputs.
meta='{"mode":"full","started":"test","seconds":0,"host":{},"commands":[],"load_before":[0],"load_after":[0],"swapouts":0,"clock_step_ns":{},"clock_read_ns":{}'
report() {
    bench/run.sh --resummarise --results "$work" >"$work/out"
    for file in out summary.md summary.json; do
        if grep -q newlabel "$work/$file"; then exit 1; fi
        if [ "$1" = original ]; then
            grep -q 'EXPERIMENT original' "$work/$file"
        elif grep -q EXPERIMENT "$work/$file"; then
            exit 1
        fi
    done
}
printf '{"meta":%s,"experiment":"# EXPERIMENT original"}}\n' "$meta" >"$work/raw.jsonl"
report original
BLEAM_EXPERIMENT=newlabel report original
printf '{"meta":%s}}\n' "$meta" >"$work/raw.jsonl"
BLEAM_EXPERIMENT=newlabel report unlabelled
BLEAM_JIT=on refuse bench/run.sh --resummarise --results "$work"
echo 'gate checks passed'
