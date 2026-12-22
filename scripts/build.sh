#!/bin/bash
# Builds build/Whisker.app. No Xcode project needed.
#
#   scripts/build.sh               for this Mac
#   scripts/build.sh --universal   Apple silicon and Intel, plus a zip
#   DEV=1 scripts/build.sh         keeps the Accessibility permission across rebuilds (see CONTRIBUTING.md)
set -euo pipefail
cd "$(dirname "$0")/.."

archs=("$(uname -m)")
[[ "${1:-}" == "--universal" ]] && archs=(arm64 x86_64)

flags=()
[[ -n "${DEMO:-}" ]] && flags=(-Xswiftc -DDEMO) # see docs/record.sh

binaries=()
jobs=()
for arch in "${archs[@]}"; do
    swift build -c release --product Whisker --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch${DEMO:+-demo}" ${flags[@]+"${flags[@]}"} &
    jobs+=($!)
    binaries+=(".build/$arch${DEMO:+-demo}/release/Whisker")
done
for job in "${jobs[@]}"; do wait "$job"; done

app=build/Whisker.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Whisker"
strip -x "$app/Contents/MacOS/Whisker"
cp Resources/Info.plist "$app/Contents/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
swift scripts/icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

sign=(codesign --force --options runtime --sign "${SIGN_IDENTITY:--}")
[[ -n "${DEV:-}" ]] && sign+=(-r='designated => identifier "io.github.theshaaer.whisker"')
"${sign[@]}" "$app"
codesign --verify --strict "$app"

if [[ "${1:-}" == "--universal" ]]; then
    ditto -c -k --keepParent "$app" build/Whisker.zip
fi
echo "Built $app"
