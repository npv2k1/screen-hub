# Screen Hub

[![CI](https://github.com/npv2k1/screen-hub/actions/workflows/ci.yml/badge.svg)](https://github.com/npv2k1/screen-hub/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Use an Android phone or tablet as a touch second display for your Mac, over USB or Wi-Fi. No account, no cloud.

> **Status: early.** Tried on one pair of devices so far: a MacBook Pro (M1 Max) and an HONOR Pad 10
> at 2560×1600 and 60 Hz. A frame took about 45 ms from capture until the tablet had decoded it, and
> about 20 ms more to show.

## Set up

You need macOS 14 or later, Android 8 or later, and a USB data cable.

1. Install adb on the Mac: `brew install android-platform-tools`
2. On the phone, turn on **Developer options → USB debugging** and plug it in. Allow the Mac.
3. Get both apps from [Releases](https://github.com/npv2k1/screen-hub/releases), or build them (below).
4. Phone: `adb install ScreenHub-android.apk`
5. Mac: unzip, move **Screen Hub** to Applications, then allow it to open, because it is not notarized:
   `xattr -dr com.apple.quarantine "/Applications/Screen Hub.app"`
6. Open it and allow **Screen Recording** (the picture) and **Accessibility** (touch). Restart the app.

The phone then opens Screen Hub by itself when you plug it in. Arrange the new display in
**System Settings → Displays**, like any other.

| Touch | Mouse |
|---|---|
| Tap | Click (twice: double-click) |
| Move one finger | Drag |
| Move two fingers | Scroll |
| Tap with two fingers | Right-click |

The menu bar icon shows the state and the latency, from capture on the Mac until the phone has
decoded the frame. Turn off **Larger Text (HiDPI)** there for more space and smaller text.

## Use it over Wi-Fi

You need Android 11 or later, and both devices on the same network. Set up over USB first, so that
the phone already trusts the Mac.

1. On the phone, turn on **Developer options → Wireless debugging**, then unplug the cable.
2. adb finds the phone by itself after a few seconds, and Screen Hub opens on it.

If nothing happens, run `adb devices`. When the phone is not listed, connect to the address and port
that the **Wireless debugging** screen shows. The port changes each time you turn it on:

```sh
adb connect 192.168.1.20:37123
```

| Error | What to do |
|---|---|
| `No route to host` | macOS probably blocks adb. Allow your terminal in **System Settings → Privacy & Security → Local Network**, then run `adb kill-server` and connect again |
| `Connection refused` | Wireless debugging is off, or the port has changed |

- Moving pictures are about as fast as over USB. The first change after a pause can take longer.
- It uses more battery, because Screen Hub keeps the phone's Wi-Fi awake while you work.
- With the cable plugged in as well, either connection may be used.
- Turn wireless debugging off on networks you do not trust.

## Build

```sh
# Mac: makes mac/dist/Screen Hub.app
cd mac && swift test && scripts/build-app.sh

# Android: needs JDK 17 or later and the Android SDK
cd android && ./gradlew testDebugUnitTest installDebug
```

An app signed ad hoc loses its macOS permissions with every build. To keep them, create a
code-signing certificate in Keychain Access and pass its name: `CODESIGN_IDENTITY="My Cert" scripts/build-app.sh`.

## How it works

```
Mac                                                        Android
CGVirtualDisplay → ScreenCaptureKit → VideoToolbox H.264 ─┐
                                                          ├ TCP over adb reverse ┬→ MediaCodec → SurfaceView
CGEvent mouse   ←  gestures  ←─────────────────────────────┘                     └─ touches, frame acks
```

- The phone reports its screen, and the Mac creates a virtual display of that shape (up to 2560×1600).
- Frames are skipped *before* encoding when the phone falls behind, so delay does not build up.
- The port is open on the Mac itself only, and a client needs a secret token that the phone gets over adb.

Details: [protocol](protocol/PROTOCOL.md) and [contributing](CONTRIBUTING.md).

## Limits

- macOS has no public API for virtual displays. `CGVirtualDisplay` is private, so a macOS update may break it.
- One phone at a time, and phones only in landscape.
- Not there yet: Wi-Fi without adb, HEVC, pen pressure, sound, use without USB debugging (Android Open Accessory).

## Alternatives

[OpenDisplay](https://github.com/peetzweg/opendisplay) (GPL-3.0) does the same for iPhone and iPad. Screen Hub shares no code with it.

## License

[MIT](LICENSE)
