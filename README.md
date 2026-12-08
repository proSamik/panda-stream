# StudioDesk

Turn an **iPad Pro into a live-streaming studio**. Your Mac only captures its screen; the iPad
is the command center where every input is mixed, and the final program goes out over RTMPS.

```
 ┌──────────── MacBook (Apple silicon) ────────────┐        ┌──────────────── iPad Pro (command center) ────────────────┐
 │ StudioSender (menu bar, sandboxed)              │        │ StudioDesk                                                │
 │ ScreenCaptureKit ─▶ VideoToolbox HEVC ─┐        │  UDP   │ ┌▶ HW decode ─▶ Mac layer ─┐                              │
 │ System audio ─────▶ AAC ───────────────┼─▶ 🔒 ──┼───────▶│ ├▶ AAC decode ─▶ mixer ───┐│                              │
 │ Clicks + cursor ───────────────────────┘        │  TCP   │ USB webcam (DJI) ─▶ cam ─┼┼▶ Metal compositor ─▶ H.264 ──┼─▶ RTMPS
 │ Commands ◀──────────────────────────────────────┼◀──────▶│ USB mic ─────────▶ mixer ┘│   scenes · zoom · cursor     │   Twitch
 └─────────────────────────────────────────────────┘ Bonjour│ Scene buttons, Go Live, Mac controls ───────────────────────┘   YouTube
                                                            └───────────────────────────────────────────────────────────┘
```

- **StudioSender (macOS 14+, Apple silicon):** a menu-bar app that captures a display, a single window, or a display with chosen apps hidden, plus the Mac's system audio. On request it also captures the Mac's camera (built-in, a USB webcam such as a DJI, or an iPhone via Continuity Camera) and microphone. It encodes in hardware and sends. It never composites, so it stays light while you build.
- **StudioDesk (iPadOS 17+):** decodes the Mac feed and captures a UVC webcam such as the DJI Osmo Pocket in webcam mode. A Metal compositor builds the scenes (Screen, Screen + Cam, Camera, Side by Side, Be Right Back) with crossfades, click auto-zoom and a redrawn cursor. It mixes the mic and Mac audio and publishes to Twitch, YouTube or any RTMPS server.
- **StudioKit:** the shared Swift package. It holds the wire protocol, the end-to-end security, transport, codecs and clock. The protocol is defined only here, so the two apps cannot drift apart.

## Security

The Mac sends nothing until an iPad is paired. Pairing works like Bluetooth's numeric
comparison: both screens show the same 6-digit code and both users confirm it. After that,
everything is encrypted end to end with fresh keys per session. See **[SECURITY.md](SECURITY.md)**.

## Getting started

Requirements: Xcode 26+ (Swift 6) and an Apple-silicon Mac.

```sh
git clone <this repo> studiodesk && cd studiodesk
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig   # add your Team ID (git-ignored)
open StudioDesk.xcworkspace
```

1. **Mac:** run the **StudioSender** scheme. Grant *Screen Recording* when asked.
2. **iPad:** run the **StudioDesk** scheme on your iPad (same Wi-Fi, or peer-to-peer).
3. On the iPad, tap **Mac** and choose your Mac. Check the code matches on both screens, then tap **Codes Match** on the iPad and **Allow** on the Mac.
4. Plug in the webcam (USB-C). In **Settings**, choose Twitch/YouTube and paste your stream key. The key is stored in the Keychain.
5. Tap scene buttons to cut, and **Go Live** when ready.

**Live comments (optional):** in **Settings ▸ Live chat**, enter your Twitch channel, your YouTube handle and your own
YouTube Data API v3 key (stored in the Keychain). Twitch needs no key. For your local builds you can pre-fill these in the
git-ignored `Config/Secrets.local.xcconfig` (see the `.example`). Never commit keys.

Without a team, the Mac app is ad-hoc signed ("Sign to Run Locally"), so it still runs for development.

## Tests

```sh
swift test --package-path Packages/StudioKit         # 82 tests: protocol, crypto, transport, codecs, loopback
xcodebuild -workspace StudioDesk.xcworkspace -scheme StudioSender -destination 'platform=macOS' test
xcodebuild -workspace StudioDesk.xcworkspace -scheme StudioDesk \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' test
```

The loopback test runs hardware encode → encrypted UDP → decode in one process and checks
that median latency stays under the brief's 80 ms target. UI tests launch both apps with
`-UITesting`, which keeps secrets in memory and disables camera, microphone and network.
It does not relax any security rule.

## Repo layout

| Path | What |
| --- | --- |
| `Packages/StudioKit` | `StudioProtocol`, `StudioSecurity`, `StudioTransport`, `StudioCodec`, `StudioClock` + tests |
| `Apps/StudioSender` | macOS app (Xcode App template), unit + UI tests |
| `Apps/StudioDesk` | iPadOS app (Xcode App template), unit + UI tests |
| `Config/Signing.xcconfig` | Shared settings, no team IDs; includes your git-ignored local file |
| `docs/BRIEF.md` | Build brief, protocol tables and as-built amendments |

## Status

Stage tags (`git tag -l 'stage-*'`) mark each tested step, so you can roll back to any of them.

| Brief milestone | Status |
| --- | --- |
| M1 Camera → compositor → RTMPS | Built. Needs a real-hardware check (DJI on iPad, 10-min Twitch stream). |
| M2 Mac screen → iPad | Built and loopback-tested. Needs a real-network latency check. |
| M3 Scenes, control, privacy, audio, ABR | Built. |
| M4 Auto-zoom + cursor | Built (click zoom, follow, idle zoom-out, cursor sprite, click pulse). Caret follow is left out because it needs the Accessibility API, which conflicts with the Mac App Store sandbox. |
| M5 Polish | Thermal/background warnings done. WebSource overlays and local backup recording are not started. |
| Extra: device verification | Native full-screen iPad app, flicker-free monitors, two-column studio (inputs left, program right), Follow zoom + magnifier (up to 6×), click zoom up to 5×. |
| Extra: live comments | Twitch (anonymous, no key) and YouTube (your own Data API key) chat in a panel on the iPad, shown to the streamer only. |
| Extra: Mac camera + mic (protocol v2) | MacBook/DJI/iPhone camera and Mac microphone stream to the iPad. Floating pickers for screen (with thumbnails), camera and mic. Mac system audio toggle, on by default. |

The **M0 hardware spikes** from the brief (DJI Pocket UVC on the iPad, its microphone, RTMPS to
Twitch) can only be confirmed on the devices.

## License

[GNU AGPL-3.0](LICENSE) © 2026 Samik Choudhury. You may use, study and modify StudioDesk. If
you distribute it or run a modified version as a service, you must publish your source under
the same licence. Contributions: see [CONTRIBUTING.md](CONTRIBUTING.md).

StudioDesk uses [HaishinKit](https://github.com/HaishinKit/HaishinKit.swift) (BSD-3-Clause) for RTMP.
