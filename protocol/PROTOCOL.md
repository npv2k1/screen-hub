# Screen Hub protocol, version 2

One TCP connection. The same framing runs over two listeners:

- **USB (adb):** The Mac listens on `127.0.0.1:38470` (plaintext); the phone reaches it through
  `adb reverse tcp:38470 tcp:38470`.
- **Wi-Fi (no adb):** The Mac listens on port `38471` (or an OS-assigned fallback port if busy)
  with **TLS 1.2+** using a persistent self-signed ECDSA P-256 certificate, and advertises
  `_screenhub._tcp` via Bonjour with TXT records `fp` (first 16 lowercase hex chars of the
  certificate's SHA-256 fingerprint) and `v` (`2`).

All integers are big-endian.

Every message is `u32 length`, then `length` bytes: `u8 type` and the body.
A string is `u8 length`, then UTF-8.

## Phone to Mac (at most 4096 bytes each)

| Type | Name | Body |
|---|---|---|
| `0x01` | HELLO | `u16 version`, `u32 width`, `u32 height`, `u32 densityDpi`, `u16 refreshHz`, `string token`, `string deviceName` |
| `0x02` | TOUCH | `u8 flags` (bit 0: cancelled), `u8 count`, then `count` × (`u8 id`, `u16 x`, `u16 y`) |
| `0x03` | ACK | `u64 pts` |

- HELLO comes first, within 5 seconds. Sizes are pixels in the orientation shown.
- TOUCH lists every finger now on the screen, not what changed. `x` and `y` go from 0 (left, top)
  to 65535 (right, bottom). `count` 0 means that all fingers were lifted.
- ACK means that the frame with this `pts`, and all before it, left the decoder. The Mac keeps at
  most 3 frames unacknowledged (4 once a decoder has stalled at 3) and uses ACK to measure latency
  on its own clock.

## Mac to phone

| Type | Name | Body |
|---|---|---|
| `0x81` | CONFIG | `u32 width`, `u32 height`, then H.264 SPS and PPS in Annex B |
| `0x82` | VIDEO | `u8 flags` (bit 0: keyframe), `u64 pts` in microseconds, then one Annex B access unit |
| `0x83` | ERROR | `u8 code`, then a UTF-8 message to the end. The Mac closes the connection after it |
| `0x84` | KEEP_AWAKE | None. The phone ignores it |

CONFIG comes before the first VIDEO, which is a keyframe, and again whenever the parameter sets change.

Phones switch Wi-Fi off between packets, which delays the next frame by 100 ms or more. So the Mac
sends KEEP_AWAKE every 20 ms when it has nothing else to send, until 10 seconds after the last touch
or change of the picture. A Wi-Fi lock on the phone did not help on the device this was measured on.

Error codes: 1 wrong version, 2 wrong token, 3 no virtual display, 4 screen capture failed,
5 replaced by another phone.

## Pairing & Token

Any program on the Mac or device on the Wi-Fi network can open the port, and a client can see the
display and move the mouse. So HELLO must carry the Mac's random secret token, checked in constant
time.

- Over **Wi-Fi**, the Mac shows a QR code containing:

  ```
  screenhub://pair?v=1&h=<ipv4>&p=<port>&t=<token>&f=<sha256_hex>&n=<percent_encoded_name>
  ```

  The Android app pins the TLS connection to the exact SHA-256 fingerprint `f` of the Mac's leaf
  certificate and discovers updated IP/port addresses on the LAN via Bonjour (`_screenhub._tcp.`)
  matching the `fp` TXT prefix.
- Over **USB (adb)**, the Mac passes the token when it opens the app (`am start --es token …`).
  The phone keeps both the adb token and the paired Wi-Fi host for later connections.

## Changing the protocol

`vectors.txt` holds one example of each message as hex. The tests of both apps read it, so update it
together with both implementations, and raise the version if old apps would misread the result.
