# Contributing

Bug reports with your Mac, macOS, phone and Android versions help most, because the video
hardware differs between devices.

## Layout

| Path | What |
|---|---|
| `mac/Sources/ScreenHubCore` | Protocol, gestures, flow control. No Apple APIs, so it also builds on Linux |
| `mac/Sources/CVirtualDisplay` | The private virtual display API, and nothing else |
| `mac/Sources/ScreenHub` | The menu bar app: capture, encoding, mouse events, adb |
| `android/app` | The phone app: network, decoder, touch |
| `protocol` | The wire format, with test vectors that both apps check |

## Changes

1. Put logic that can be tested without hardware in `ScreenHubCore`, with a test.
2. Run `swift test` in `mac` and `./gradlew testDebugUnitTest lintDebug` in `android`.
3. Say in the pull request which Mac and phone you tried it on.
4. Use [Conventional Commits](https://www.conventionalcommits.org), such as `fix(android): …`.

Do not copy code from GPL projects such as OpenDisplay: Screen Hub is MIT.

## Releases

Push a tag such as `v0.1.0`. CI builds both apps and publishes them.

For APKs that can update each other, set these repository secrets once: `ANDROID_KEYSTORE_BASE64`,
`ANDROID_KEYSTORE_PASSWORD` (for both the store and the key) and `ANDROID_KEY_ALIAS`.
