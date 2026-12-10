<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt="Panda Stream app icon: a panda peeking over an iPad, holding a microphone"></p>

<p align="center">
  <a href="https://github.com/proSamik/panda-stream/stargazers"><img src="https://img.shields.io/github/stars/proSamik/panda-stream?style=social&label=Star%20this%20repo" alt="Star this repo on GitHub"></a>
  &nbsp;
  <img src="https://visitor-badge.laobi.icu/badge?page_id=proSamik.studiodesk&left_text=Page%20views" alt="Page views">
  &nbsp;
  <a href="https://github.com/sponsors/prosamik"><img src="https://img.shields.io/badge/Sponsor-%E2%9D%A4-db61a2?logo=githubsponsors&logoColor=white" alt="Sponsor on GitHub"></a>
</p>

# Panda Stream

Turn an **iPad Pro into a live-streaming studio**. Your Mac only captures its screen; the iPad
is the command center where every input is mixed, and the final program goes out over RTMPS.

> Want to mirror and control your iPhone or iPad from the Mac instead? See [Device Mirroring](https://github.com/proSamik/device-mirroring).

![Panda Stream architecture: the Mac captures and encrypts, the iPad decodes, composites and streams over RTMPS](docs/images/architecture.png)

<sub>Diagram source: [docs/images/architecture.excalidraw](docs/images/architecture.excalidraw). Open it at excalidraw.com to edit.</sub>

### Screenshots

![Panda Stream on iPad: the Mac screen and camera monitors on the left, the Stream Preview with the camera bubble on the right, and the scene buttons below](docs/images/ipad-studiodesk.png)

<p align="center"><img src="docs/images/mac-studiosender.png" width="420" alt="Panda Stream Sender on the Mac: streaming to the paired iPad, Screen Recording allowed, one trusted iPad"></p>

<sub>Real screenshots from an iPad Pro M4 and a MacBook Air M2. The person on camera is an AI-generated stand-in, sent through OBS's virtual camera.</sub>

- **Panda Stream Sender (macOS 14+, Apple silicon):** a menu-bar app that captures a display, a single window, or a display with chosen apps hidden, plus the Mac's system audio. On request it also captures the Mac's camera (built-in, a USB webcam such as a DJI, or an iPhone via Continuity Camera) and microphone. It encodes in hardware and sends. It never composites, so it stays light while you build.
- **Panda Stream (iPadOS 17+):** decodes the Mac feed and captures a UVC webcam such as the DJI Osmo Pocket in webcam mode. A Metal compositor builds the scenes (Screen, Screen + Cam, Camera, Side by Side, Be Right Back) with crossfades, click auto-zoom and a redrawn cursor. It mixes the mic and Mac audio and publishes to Twitch, YouTube or any RTMPS server.
- **StudioKit:** the shared Swift package. It holds the wire protocol, the end-to-end security, transport, codecs and clock. The protocol is defined only here, so the two apps cannot drift apart.

## Performance

Measured on real hardware on 8 Dec 2026, during private YouTube test streams: a 3-minute stream and a 5-minute
"feature tour" (click zoom, follow zoom, magnifier on click and on follow, and every scene) with a sync clapper on the Mac.

| | Mac: Panda Stream Sender | iPad: Panda Stream |
|---|---|---|
| Hardware | MacBook, Apple M2, 8 CPU cores (4P + 4E), 24 GB | iPad Pro 11" M4, 9 CPU cores (3P + 6E), 8 GB |
| Memory | ~157 MB | ~130 MB |
| CPU, as % of one core | 10–28 % | ~17 % ¹ |
| CPU, as share of all cores | 1.3–3.5 % of 8 cores | ~1.9 % of 9 cores ¹ |
| Video | screen 31–50 fps, camera 29–30 fps (one dip to 19) | composites at 30 fps |
| Mac to iPad round trip | 9–33 ms | |
| Output | | 5.5–6.5 Mbps RTMPS, **0 dropped frames** |
| Wi-Fi between devices | ~21 Mbps | |

¹ Measured with Instruments while the iPad was compositing the Mac screen and camera without streaming. When live,
video and audio encoding run on the iPad's hardware media engine, so CPU rises only a little.

Video encoding and decoding run on Apple's media engines on both devices, so they barely show up as CPU. Both apps
leave more than 95 % of their device's CPU free.

### Estimate: everything on the Mac

For comparison, this estimates a Mac-only setup on the same M2, which captures, composites and streams by itself the
way desktop streaming apps do. **It is an estimate, not a measurement:** it adds up the parts measured above.

| Work | Done where today | Mac-only estimate (M2) |
|---|---|---|
| Screen + camera capture and encode | Mac (measured 10–28 % of a core, 157 MB) | same |
| Decode + Metal compositing (zoom, magnifier, scenes) | iPad (measured ~17 % of an M4 core, 130 MB) | about 20–25 % of an M2 core ² |
| Program encode + RTMPS upload | iPad (hardware encoder) | about 3–5 % of a core, plus the Mac's encoder |
| **Total on the Mac** | **10–28 % of one core, ~157 MB** | **about 35–60 % of one core (4–8 % of all 8 cores), ~300 MB** |

² An M2 core is a little slower than an M4 core, so the same work takes a larger share.

In short, splitting the work roughly halves the Mac's streaming load and keeps compositing and the upload off the
machine you're building on. The Mac also never holds the stream key.

## Security

The Mac sends nothing until an iPad is paired. Pairing works like Bluetooth's numeric
comparison: both screens show the same 6-digit code and both users confirm it. After that,
everything is encrypted end to end with fresh keys per session. See **[SECURITY.md](SECURITY.md)**.

## Getting started

Requirements: Xcode 26+ (Swift 6) and an Apple-silicon Mac.

```sh
git clone https://github.com/proSamik/panda-stream.git && cd panda-stream
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig   # add your Team ID (git-ignored)
open StudioDesk.xcworkspace
```

1. **Mac:** run the **StudioSender** scheme, which builds Panda Stream Sender. Grant *Screen Recording* when asked.
2. **iPad:** run the **StudioDesk** scheme, which builds Panda Stream, on your iPad (same Wi-Fi, or peer-to-peer).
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
| `Apps/StudioSender` | macOS app, Panda Stream Sender (Xcode App template), unit + UI tests |
| `Apps/StudioDesk` | iPadOS app, Panda Stream (Xcode App template), unit + UI tests |
| `Config/Signing.xcconfig` | Shared settings, no team IDs; includes your git-ignored local file |
| `docs/BRIEF.md` | Build brief, protocol tables and as-built amendments |

The code keeps its original names (StudioDesk, StudioSender, StudioKit) for targets, schemes and folders. The apps
themselves are called Panda Stream (iPad) and Panda Stream Sender (Mac).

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

## Related project

**[Device Mirroring](https://github.com/proSamik/device-mirroring)** mirrors your iPhone or iPad to your Mac over a
direct peer-to-peer link, lets you control it with the mouse and keyboard, turns its camera into a Mac webcam, and lets
AI agents see and control it through a built-in MCP server. Same author, same open-source license.

## Sponsor

Panda Stream is free and open source. If it saves you time, please consider
[sponsoring me on GitHub](https://github.com/sponsors/prosamik). It keeps the project going.

## License

[GNU AGPL-3.0](LICENSE) © 2026 Samik Choudhury. You may use, study and modify Panda Stream. If
you distribute it or run a modified version as a service, you must publish your source under
the same licence. Contributions: see [CONTRIBUTING.md](CONTRIBUTING.md).

Panda Stream uses [HaishinKit](https://github.com/HaishinKit/HaishinKit.swift) (BSD-3-Clause) for RTMP.
