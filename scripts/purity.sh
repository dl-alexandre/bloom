#!/bin/sh
# The pure packages must not reach the host. `caps: []` stops most ways and allows two by design:
# `std.perf`, where a program times itself, and a `needs` row that asks the caller for a clock.
# See ADR 0004. Tests are left out: they count allocations. `vm` asks its caller for one thing more, the `Gate` to native
# libraries, which it only names: see ADR 0014.
cd "$(dirname "$0")/.." || exit 1
sources=$(ls runtime/*.blood guest/*.blood beam/*.blood regex/*.blood vm/*.blood | grep -v '_tests\.blood$')
# shellcheck disable=SC2086
found=$(grep -HnE 'std\.perf|needs \{|Unsafe|\<extern\>' $sources | grep -vE '^[^:]+:[0-9]+: *//|^vm/(libraries|drivers|driver_table|shared)\.blood:.* needs \{ Gate \}')
if [ -n "$found" ]; then echo "$found"; echo "runtime/, guest/, beam/, regex/ and vm/ must be pure"; exit 1; fi
for package in runtime guest beam regex vm; do
  grep -q '^ *caps: \[\]' "$package/package.blood" || { echo "$package has no caps: []"; exit 1; }
done
echo "runtime, guest, beam, regex and vm: no host access, no Unsafe"
