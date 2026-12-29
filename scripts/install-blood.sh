#!/bin/sh
# Installs the pinned Blood into $1 (default .toolchain) after checking it against the checksum
# recorded here, then the packages this repository uses. A nightly or newer release is a deliberate change
# of this file, never a surprise.
set -e
dir=${1:-$(dirname "$0")/../.toolchain}
version=0.0.26
case "$(uname -s) $(uname -m)" in
"Linux x86_64") host=linux-x86_64 sha=48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6 ;;
"Linux aarch64") host=linux-arm64 sha=5dfb7513c951b806aa32caf6c2bfedefd07e509571634624f5f27062ad219870 ;;
"Darwin arm64") host=macos-arm64 sha=d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028 ;;
*) echo "no Blood toolchain for $(uname -sm)" >&2; exit 1 ;;
esac
mkdir -p "$dir"
archive="$dir/blood.tar.gz"
curl -sSfL --retry 3 --proto '=https' -o "$archive" \
  "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-$host.tar.gz"
if command -v sha256sum >/dev/null; then sum=$(sha256sum "$archive"); else sum=$(shasum -a 256 "$archive"); fi
[ "${sum%% *}" = "$sha" ] || { echo "blood $version does not match its checksum" >&2; exit 1; }
tar xzf "$archive" -C "$dir"
rm "$archive"
"$dir/blood" --version

# The packages of package.lock, into the Blood cache. Without them nothing here builds.
if [ $# = 0 ]; then cd "$(dirname "$0")/.." && scripts/blood pkg fetch; fi
