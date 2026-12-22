#!/bin/bash
# Records the images in this folder from the real settings window. Quit Whisker first.
# Needs Accessibility access for Whisker; otherwise the permission notice ends up in the recordings.
set -euo pipefail
cd "$(dirname "$0")/.."
DEMO=1 DEV=1 scripts/build.sh
for language in en ar es fr; do
    open -g -n -W build/Whisker.app --args --demo "$PWD/docs" -AppleLanguages "($language)"
done
rm -rf build/Whisker.app # never ship a demo build
