#!/bin/bash
# Runs the unit tests. Without Xcode, incremental builds lose track of the testing macros, so name them explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
# Every language must translate the same strings.
keys() { plutil -convert json -o - "$1" | plutil -convert xml1 -o - - | grep '<key>' | sort; }
for language in Resources/{ar,es,fr}.lproj; do
    diff <(keys Resources/ar.lproj/Localizable.strings) <(keys "$language/Localizable.strings") || { echo "error: $language differs from ar.lproj"; exit 1; }
done

plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
flags=()
[[ -d "$plugins" ]] && flags=(-Xswiftc -plugin-path -Xswiftc "$plugins")
swift test --scratch-path .build/tests ${flags[@]+"${flags[@]}"} "$@"
