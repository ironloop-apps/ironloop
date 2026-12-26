#!/usr/bin/env bash
# Builds the soak and prints where the program is. Any extra options go to `swift build`.
set -euo pipefail
cd "$(dirname "$0")/.."
# Without the flag SwiftPM doesn't notice a line added to Soak/sources.txt.
options=(-c release --disable-build-manifest-caching --product IronloopSoak "$@")
swift build "${options[@]}" >&2
echo "$(swift build "${options[@]}" --show-bin-path)/IronloopSoak"
