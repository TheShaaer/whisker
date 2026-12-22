# Contributing

- `Sources/WhiskerCore` is pure logic (configuration, gesture recognition, scroll physics) and is unit tested: `scripts/test.sh`.
- `Sources/Whisker` talks to macOS: event tap, gesture events, settings window.

## Live test

`scripts/test.sh` can't check what macOS does with the events. The app has an end-to-end test for that. It moves the pointer and opens Mission Control for about 40 seconds, and needs Accessibility access and a second Space:

```bash
open build/Whisker.app --args --self-test /tmp/whisker.txt
```

Quit Whisker first. Please run it for changes to the engine or gesture events.

## Keeping the Accessibility permission while developing

macOS ties the permission to the exact build of an unsigned app, so every rebuild loses it. `DEV=1 scripts/build.sh` ties it to the bundle identifier instead. Don't distribute such a build: any app could claim the same identifier and inherit the permission.

## Translations

Copy `Resources/es.lproj`, translate the right-hand side, and add the language to `CFBundleLocalizations` in `Resources/Info.plist`, to `AppLanguage` in `Sources/Whisker/AppModel.swift` and to the check in `scripts/test.sh`.
