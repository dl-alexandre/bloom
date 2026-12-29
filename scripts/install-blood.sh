#!/bin/sh
# Installs the pinned Blood into $1 (default .toolchain) after checking it against the checksum
# recorded here, then the packages this repository uses. A nightly or newer release is a deliberate change
# of this file, never a surprise.
set -e
dir=${1:-$(dirname "$0")/../.toolchain}
version=0.0.23
case "$(uname -s) $(uname -m)" in
"Linux x86_64") host=linux-x86_64 sha=22bc7b4896607dfc0d69dab91db54416b94367b81646e77d12054f682866ec9a ;;
"Linux aarch64") host=linux-arm64 sha=d91624e00ac7560d213b17b6e0e44bd147710971a15a4fbd6985bf6efb506d7e ;;
"Darwin arm64") host=macos-arm64 sha=f211878a859e2c230a952092a10b07979783afc18d68ab321f4ea927c3e34355 ;;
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
