# Screen Hub

[![CI](https://github.com/npv2k1/screen-hub/actions/workflows/ci.yml/badge.svg)](https://github.com/npv2k1/screen-hub/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Use an Android phone or tablet as a touch second display for your Mac, over USB or Wi-Fi. No account, no cloud.

> **Status: early.** Tried on one pair of devices so far: a MacBook Pro (M1 Max) and an HONOR Pad 10
> at 2560×1600 and 60 Hz. A frame took about 45 ms from capture until the tablet had decoded it, and
> about 20 ms more to show.

## Set up over Wi-Fi (no adb required)

You need macOS 14 or later, Android 8 or later, and both devices on the same Wi-Fi network.

1. Get both apps from [Releases](https://github.com/npv2k1/screen-hub/releases), or build them (below).
2. Install `ScreenHub-android.apk` on your phone or tablet.
3. Mac: unzip, move **Screen Hub** to Applications, then allow it to open, because it is not notarized:
   `xattr -dr com.apple.quarantine "/Applications/Screen Hub.app"`
4. Open Screen Hub on the Mac and allow **Screen Recording** (the picture), **Accessibility** (touch), and **Local Network** (Wi-Fi). Restart the app if prompted.
5. Click the Screen Hub menu bar icon → **Pair over Wi-Fi (QR Code)…**
6. Open Screen Hub on Android, tap **Scan QR Code**, and scan the QR code on the Mac.

After pairing once, opening Screen Hub on both devices on the same Wi-Fi connects automatically — even if your Mac's IP address changes (via Bonjour/NSD). All traffic is encrypted with TLS 1.2+ pinned to your Mac's certificate fingerprint.

Arrange the new display in **System Settings → Displays**, like any other.

| Touch | Mouse |
|---|---|
| Tap | Click (twice: double-click) |
| Move one finger | Drag |
| Move two fingers | Scroll |
| Tap with two fingers | Right-click |

The menu bar icon shows the state and the latency, from capture on the Mac until the phone has
decoded the frame. Turn off **Larger Text (HiDPI)** there for more space and smaller text.

## Use it over USB (adb)

You can also use a USB data cable with **Developer options → USB debugging** enabled:

1. Install adb on the Mac: `brew install android-platform-tools`
2. Turn on **USB debugging** on the phone, plug it in, and allow the Mac.
3. When Screen Hub is running on both devices, the phone connects over `adb reverse` automatically and prefers USB while plugged in.

- Moving pictures are about as fast over Wi-Fi as over USB. The first change after a pause can take longer.
- It uses more battery over Wi-Fi, because Screen Hub keeps the phone's Wi-Fi awake while you work.
- If the Mac's certificate changes, Android asks you to re-scan the QR code.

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
Mac                                                                   Android
CGVirtualDisplay → ScreenCaptureKit → VideoToolbox H.264 ─┐
                                                          ├ TLS + Bonjour (Wi-Fi) ─┬→ MediaCodec → SurfaceView
CGEvent mouse   ←  gestures  ←────────────────────────────┴ TCP over adb reverse ──┘ └─ touches, frame acks
```

- The phone reports its screen, and the Mac creates a virtual display of that shape (up to 2560×1600).
- Frames are skipped *before* encoding when the phone falls behind, so delay does not build up.
- Over Wi-Fi, the connection uses TLS 1.2+ pinned to the SHA-256 fingerprint from the QR code, plus a secret token.
- Over USB, the loopback port is open on the Mac itself only, and the client gets the secret token over adb.

Details: [protocol](protocol/PROTOCOL.md) and [contributing](CONTRIBUTING.md).

## Limits

- macOS has no public API for virtual displays. `CGVirtualDisplay` is private, so a macOS update may break it.
- One phone at a time, and phones only in landscape.
- Not there yet: USB without debugging (Android Open Accessory), HEVC, pen pressure, sound.

## Alternatives

[OpenDisplay](https://github.com/peetzweg/opendisplay) (GPL-3.0) does the same for iPhone and iPad. Screen Hub shares no code with it.

## License

[MIT](LICENSE)
