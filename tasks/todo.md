# MVP over USB

- [x] Protocol with shared test vectors
- [x] Mac: virtual display, capture, H.264, mouse events, adb, menu bar
- [x] Android: decoder, full screen, touch, reconnect
- [x] CI, release workflow, MIT, docs
- [ ] Try on a real Mac and phone: picture, click, drag, scroll
- [ ] Measure latency with a 240 fps video. Gate: under 50 ms
- [ ] Run for 1 hour: no disconnect, Mac not hot

# Later

- [x] Wi-Fi with Bonjour, QR pairing, and pinned TLS (no adb required)
- [ ] Android Open Accessory, so that USB debugging is not needed over cable
- [ ] HEVC, pen pressure, portrait, mirror mode as a fallback if the private API breaks
