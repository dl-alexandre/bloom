#!/bin/sh
# Installs the pinned Blood into $1 (default .toolchain) after checking it against the checksum
# recorded here, then the packages this repository uses. A nightly or newer release is a deliberate change
# of this file, never a surprise.
set -e
dir=${1:-$(dirname "$0")/../.toolchain}
version=0.0.24
case "$(uname -s) $(uname -m)" in
"Linux x86_64") host=linux-x86_64 sha=e17a873659d8efbc8b772a50fdfda5d4caa34918f03d69b7bbc519028aceda94 ;;
"Linux aarch64") host=linux-arm64 sha=668b100fa33ad18a6ecd06977bf758c0c24eccdcdf2ea8f813d37d83c7f483d9 ;;
"Darwin arm64") host=macos-arm64 sha=092cfc0b1a1b47b59e237d0ccf419a0c39ccc57e2f88b348fea947490574fac7 ;;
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
