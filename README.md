<div align="center">
<img src="docs/icon.png" width="128" alt="">

# Whisker

**Trackpad gestures and better scrolling for any mouse on macOS.**
Free, open source, no account, no network access.

[Download](https://github.com/TheShaaer/whisker/releases/latest) · [How to use](#how-to-use) · [العربية](README.ar.md)

<img src="docs/buttons.gif" width="480" alt="Recording a new mouse action in Whisker">
</div>

## What it does

**Buttons.** Click, double-click, hold, click and drag, or click and scroll with the wheel button and side buttons. Combine them with ⌃ ⌥ ⇧ ⌘ or with another held button.

- Drag to move between Spaces, or open Mission Control and App Exposé
- Drag to scroll in any direction, with inertia, and swipe between pages
- Scroll to zoom, show the desktop, or scroll sideways
- Look Up, Smart Zoom, Back, Forward, media keys, any keyboard shortcut, or open an app or file
- Auto Scroll: click once, then move the pointer to keep scrolling

**Scrolling.** Three smoothness levels, adjustable speed, precise slow scrolling, faster repeated swipes, and separate direction settings for up and down and for sideways that leave the trackpad alone. Hold a key to zoom, scroll sideways, scroll precisely or scroll quickly.

**Pointer.** Set the speed for each mouse, and turn acceleration off so the same hand movement always covers the same distance.

**Extras**

- Separate settings per mouse, or switch Whisker off for one mouse
- Separate settings per app, or switch Whisker off in one app
- A button that only has a drag or scroll action still does its normal click
- Import and export settings as JSON
- A warning when another mouse app is running at the same time
- English, العربية, Español and Français

## Install

1. Download `Whisker.zip` from [Releases](https://github.com/TheShaaer/whisker/releases/latest), unzip it and move Whisker to Applications.
2. The app isn't notarized by Apple, so macOS blocks the first launch. Open it once, then go to **System Settings › Privacy & Security** and choose **Open Anyway**.
3. Allow Whisker under **Privacy & Security › Accessibility**. macOS requires this for any app that changes mouse input.

From macOS 27.3 this list is called **System & App Protection Override**: click **+**, add Whisker from Applications and choose **Override System Protections**. macOS shows the same warning for every app that changes what your mouse or keys do.

After updating, macOS may ask for the Accessibility permission again. Remove the old Whisker entry and add the new one.

Requires macOS 14 or later.

## How to use

### Add an action to a button

1. Open Whisker and go to **Buttons**.
2. Move the pointer into the dashed field.
3. Do what you want to use on your mouse: click, double-click, hold, press and drag, or press and scroll. Hold ⌃ ⌥ ⇧ ⌘ or another mouse button at the same time for a combination.
4. The new action appears in the list. Choose what it does from the menu on its right.

**Presets** replaces the whole list with a ready-made set. *All trackpad gestures* gives you this:

| | Button 4 | Button 5 |
|---|---|---|
| **Click** | Look Up & Quick Look | Smart Zoom |
| **Press and drag** | Left or right: Spaces<br>Up: Mission Control<br>Down: App Exposé | Scroll in any direction, swipe between pages |
| **Press and scroll** | Desktop & Launchpad | Zoom |

On most mice button 4 and button 5 are the two on the side. *Mouse with 3 buttons* puts gestures on the wheel button instead.

### Tune scrolling

<img src="docs/scrolling.gif" width="420" align="right" alt="Changing smoothness, speed and direction">

- **Smoothness.** *Off* reacts at once, in fixed steps. *Regular* adds a short glide. *High* glides like a trackpad, with momentum.
- **Speed.** *macOS* keeps the system's distance. The others use Whisker's own acceleration.
- **Precision.** Slow turns of the wheel move the page by small amounts.
- **Reverse direction.** Flips the mouse wheel only. **Reverse sideways direction** does the same for wheels that tilt or turn sideways.
- **Hold while scrolling.** By default ⇧ scrolls sideways, ⌘ zooms, ⌥ scrolls precisely and ⌃ scrolls quickly.

<br clear="right">

### Scroll without turning the wheel

Record a click of the wheel button under **Buttons** and choose **Auto Scroll**. Click once and move the pointer away from the mark: the farther you go, the faster it scrolls. Click again, or turn the wheel, to stop.

### Give each mouse its own settings

<img src="docs/mice.png" width="420" align="right" alt="Pointer speed and acceleration for one mouse">

1. Go to **Mice**. The one you are using is marked *In use*.
2. Turn on **Change how the pointer moves** to set the pointer speed and switch acceleration off. Quitting Whisker gives macOS its own values back.
3. Choose **Own settings** to give the mouse its own buttons and scrolling, then pick it under **Settings for** in **Buttons** and **Scrolling**.

Settings of an app win over settings of a mouse.

<br clear="right">

### Use extra Logitech buttons (beta)

macOS never hears about some buttons on MX mice, such as the thumb button and the one behind the wheel. Quit Logitech's own software, turn on **Mice › Use extra Logitech buttons**, then record the button like any other. Only buttons with an action are taken over, and they go back to normal when Whisker quits.

This part was written from the public description of the protocol and has only been tested against a simulated mouse. If you own one, please [tell us](https://github.com/TheShaaer/whisker/issues) how it goes. The side wheel of these mice works without it.

### Use different settings in one app

<img src="docs/apps.gif" width="420" align="right" alt="Adding Safari and giving it its own scrolling">

1. Go to **Apps** and add the app.
2. Choose **Own settings**, or **Whisker off** for games and other apps that handle the mouse themselves.
3. In **Buttons** and **Scrolling**, pick the app under **Settings for** and change what you like.

<br clear="right">

### Change the language

Whisker follows your Mac's language and falls back to English. Choose another one in **General › Language**.

| العربية | Español | Français |
|---|---|---|
| <img src="docs/language-ar.png" alt="Arabic interface"> | <img src="docs/language-es.png" alt="Spanish interface"> | <img src="docs/language-fr.png" alt="French interface"> |

### Find the settings again

Whisker has no Dock or menu bar icon while it works. Open the app again to see its settings, or turn on **General › Show in menu bar**. Turn on **Open at login** there too, so it's running after a restart.

## If something doesn't work

- **Nothing happens at all.** Check **System Settings › Privacy & Security › Accessibility**. If Whisker is listed and on, remove it with **−** and add it again.
- **Gestures are erratic.** Quit other mouse apps. Whisker warns you when another app is changing the same input.
- **An extra button isn't recognised.** The maker's software may be handling it. Quit that software. For Logitech mice, see [above](#use-extra-logitech-buttons-beta).
- **The pointer still feels different after a crash.** Open Whisker and quit it, or reconnect the mouse.

## Build it yourself

You only need Apple's Command Line Tools, not Xcode.

```bash
git clone https://github.com/TheShaaer/whisker && cd whisker && scripts/build.sh && open build/Whisker.app
```

## Good to know

- Developed and tested on macOS 27.0 with Apple silicon. Other versions and Intel Macs are built but untested; please [report](https://github.com/TheShaaer/whisker/issues) what you find.
- Spaces, zoom and other gestures rely on undocumented macOS behaviour, so a macOS update can break them.
- macOS 27.3 changes how the permission is given. Whisker is prepared for it, but that hasn't been tested on 27.3 yet.
- Two mice of the same model share their settings.
- Extra buttons that only work through the maker's own software don't reach Whisker, except on Logitech mice.
- The Magic Mouse isn't supported.
- Per-app settings follow the frontmost app, not the window under the pointer.

## License

[MIT](LICENSE)
