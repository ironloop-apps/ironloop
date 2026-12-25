#!/usr/bin/env bash
# Runs the logic unit tests on Linux (or macOS) with SwiftPM, in under half a minute.
# UI, SwiftData and crypto tests still run only in CI (xcodebuild on macOS).
set -euo pipefail
cd "$(dirname "$0")/.."
swift test "$@" 2>&1 | grep -v -E "unhandled; explicitly declare|^    /.*\.(swift|yml|plist|xcassets|json|md)$"
