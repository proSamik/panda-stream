# Panda Stream — Build Brief (Mac sender + iPad compositor)

Dec 8, 2026, @Sandeep Mishra

## Overview

Panda Stream turns an iPad Pro M4 into a live-streaming studio, so the MacBook used for development does not have to stream. One Swift monorepo holds two native apps: **Panda Stream Sender** (macOS, target `StudioSender`) captures the Mac screen and sends it to the iPad, and **Panda Stream** (iPadOS, target `StudioDesk`) composites the Mac screen with a DJI Osmo Pocket 4 webcam and publishes the result to RTMPS.

**Problem.** Running OBS and builds together on a 24 GB MacBook Air overloads it. The sender must use under 250 MB of RAM and under 10% CPU. All compositing and the final encode move to the iPad.

**Hardware**

| Device | Role | Connection |
| --- | --- | --- |
| MacBook Air, Apple silicon, 24 GB | Dev machine + screen source | Wi-Fi to iPad |
| iPad Pro M4 (USB-C, Thunderbolt) | Compositor, encoder, control UI | Wi-Fi, USB-C |
| DJI Osmo Pocket 4 | Camera + mic, UVC webcam mode | USB-C into iPad |

**In scope (v1)**

- Mac screen capture (full display, single window, or display with apps excluded) streamed to iPad at low latency
- DJI Pocket 4 as a UVC camera on iPad
- Metal compositor with scenes, layouts and overlays
- Auto-zoom on Mac clicks, with a cursor redrawn on the iPad
- Two-way control channel (iPad drives the Mac sender)
- Audio mix: Mac system audio + DJI mic
- Publish H.264/AAC to RTMPS (Twitch, YouTube)

**Out of scope (v1)**

- Capturing other iPad apps (ReplayKit broadcast extension): a later spike
- Hardware capture cards
- Recording to disk beyond a simple local backup
- Multistreaming to several platforms at once
- Windows or Linux senders

## Repo layout

One Git repo holds one Xcode workspace with two app targets and a local Swift package that both apps import. The protocol lives only in the package, so the sender and receiver cannot drift apart.

```
panda-stream/
├─ StudioDesk.xcworkspace
├─ Packages/
│  └─ StudioKit/                 # shared Swift package (macOS 14+, iPadOS 17+)
│     ├─ Sources/
│     │  ├─ StudioProtocol/      # packet framing, control messages (Codable), versioning
│     │  ├─ StudioTransport/     # NWListener/NWBrowser/NWConnection wrappers, Bonjour
│     │  ├─ StudioCodec/         # VTCompressionSession / VTDecompressionSession wrappers
│     │  └─ StudioClock/         # shared timestamps, clock-offset estimation
│     └─ Tests/                  # unit tests for framing, reassembly, codec round-trip
├─ Apps/
│  ├─ StudioSender/              # macOS menu-bar app (SwiftUI MenuBarExtra)
│  │  ├─ Capture/                # ScreenCaptureKit stream + source picker
│  │  ├─ Input/                  # click + cursor + caret event monitor
│  │  ├─ Audio/                  # system audio from SCStream → AAC/PCM
│  │  └─ Session/                # wires capture → encoder → transport, handles commands
│  └─ StudioDesk/                # iPadOS app (SwiftUI + Metal)
│     ├─ Sources/                # MacScreenSource, CameraSource, ImageSource, TextSource
│     ├─ Compositor/             # Metal renderer, scene graph, shaders, zoom animator
│     ├─ Audio/                  # AVAudioEngine mixer, sync offset
│     ├─ Output/                 # HaishinKit RTMPS publisher, stats
│     └─ UI/                     # program/preview, scene buttons, settings, health
├─ Tools/
│  └─ FakeSender/                # CLI that sends a test pattern using StudioKit (for iPad work without the Mac app)
├─ docs/BRIEF.md                 # this brief
└─ README.md
```

**Toolchain**

- Swift 6 with strict concurrency, Xcode 16 or later
- Minimum OS: macOS 14 (sender) and iPadOS 17 (external cameras need iPadOS 17)
- Dependencies: HaishinKit (Swift Package Manager) on iPad only, for RTMPS. Nothing else without asking.
- Bonjour service type `_studiodesk._udp` (video) and `_studiodesk-ctl._tcp` (control), declared in both Info.plist files under `NSBonjourServices`, with an `NSLocalNetworkUsageDescription`
- Required usage strings: Screen Recording (Mac), Camera and Microphone (iPad)

## Wire protocol

The protocol has two channels: UDP for media, where a late packet is useless, and TCP for control and input, where nothing may be lost. Both are defined only in `StudioProtocol` and carry a protocol version so mismatched builds refuse to connect.

**Discovery and connection**

1. The Mac sender advertises `_studiodesk-ctl._tcp` and `_studiodesk._udp` with `NWListener`, `includePeerToPeer = true` (works over AWDL even on a poor router).
2. The iPad finds the Mac with `NWBrowser`, opens the TCP control connection first and sends `hello`.
3. After `helloAck`, the iPad opens the UDP media flow. The Mac starts sending on the first `start` command.
4. Use `NWParameters` with `noDelay = true` on TCP and `serviceClass = .interactiveVideo` on UDP.

**Media packets (UDP)**

Every datagram has a fixed 24-byte big-endian header, then at most 1,200 bytes of payload, so no packet is split by Wi-Fi.

| Field | Bytes | Meaning |
| --- | --- | --- |
| magic | 2 | `0x5344` ("SD") |
| version | 1 | protocol version, starts at 1 |
| kind | 1 | 1 = video, 2 = audio |
| flags | 1 | bit 0 keyframe, bit 1 parameter sets included |
| reserved | 1 | 0 |
| frameSeq | 4 | increases by 1 per encoded frame or audio packet |
| fragIndex | 2 | index of this fragment |
| fragCount | 2 | total fragments in the frame |
| ptsMicros | 8 | capture time, Mac host clock, microseconds |
| payloadLen | 2 | bytes of payload in this datagram |

- **Video payload:** one encoded access unit, length-prefixed NAL units (AVCC/HVCC style). Every keyframe carries the parameter sets (VPS/SPS/PPS) in front, flagged by bit 1.
- **Audio payload:** one AAC-LC frame, 48 kHz stereo, 128 kbps. It always fits in one datagram.
- **Reassembly:** the receiver keeps at most 3 frames in flight. A frame missing fragments 2 frame-intervals after its first fragment is dropped. The receiver then sends `requestKeyframe` and drops non-key frames until a keyframe arrives.

**Control and input messages (TCP)**

Each message is a 4-byte big-endian length, then UTF-8 JSON of one `Codable` enum with a `type` field.

| type | Direction | Payload | Purpose |
| --- | --- | --- | --- |
| `hello` / `helloAck` | iPad ↔ Mac | version, device name, display size + scale | Handshake, version check |
| `listSources` / `sources` | iPad ↔ Mac | displays, windows (id, app, title), apps | Source picker on iPad |
| `selectSource` | iPad → Mac | display id + excluded bundle ids, or window id | Change what is captured |
| `setVideoConfig` | iPad → Mac | width, height, fps, bitrate, codec (hevc/h264) | Quality control |
| `start` / `stop` | iPad → Mac | none | Start or stop media |
| `privacy` | iPad → Mac | on/off | Mac sends a black frame and pauses capture |
| `requestKeyframe` | iPad → Mac | none | Recover after loss |
| `stats` | iPad → Mac | loss %, jitter ms, decode ms, every 1 s | Adaptive bitrate |
| `ping` / `pong` | both | sender time | Round-trip time and clock offset |
| `cursor` | Mac → iPad | x, y (0–1), ptsMicros, visible, about 60 Hz | Redrawn cursor, follow-zoom |
| `cursorImage` | Mac → iPad | PNG, hotspot, on change only | Cursor shape |
| `click` | Mac → iPad | x, y (0–1), button, ptsMicros | Auto-zoom trigger |
| `caret` | Mac → iPad | rect (0–1), ptsMicros | Optional typing follow |
| `error` | both | code, message | Surface problems in the UI |

Clicks, cursor moves and frames all carry the Mac's own `ptsMicros`, so the iPad lines them up exactly without syncing clocks. `ping` is only used to show measured latency.

## Mac sender (Panda Stream Sender)

Panda Stream Sender is a menu-bar app that only captures, encodes and sends. It never composites, scales on the CPU or keeps frames around, which keeps it under 250 MB of RAM and under 10% CPU at 1440p60.

**1. Capture (ScreenCaptureKit)**

- `SCShareableContent` lists displays, windows and apps for the `sources` message.
- `SCContentFilter` supports three modes: whole display, display minus excluded apps (for example password managers, Slack), or a single window.
- `SCStreamConfiguration`: `pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`, `minimumFrameInterval = 1/60` (or 1/30), `queueDepth = 3`, `showsCursor = false` (the iPad draws the cursor), `capturesAudio = true`, `excludesCurrentProcessAudio = true`.
- Default output size = the display's native pixel size, capped at 2560 px wide. Scaling, if any, is done by ScreenCaptureKit on the GPU.
- Frames whose `SCFrameStatus` is not `.complete` are skipped. When the screen is idle, the encoder is fed the last frame at 5 fps so the iPad keeps receiving.

**2. Encode (VideoToolbox)**

- One `VTCompressionSession`, HEVC Main by default (H.264 High as a fallback setting).
- Encoder specification: `kVTVideoEncoderSpecification_EnableLowLatencyRateControl = true`, `RequireHardwareAcceleratedVideoEncoder = true`.
- Properties: `RealTime = true`, `AllowFrameReordering = false`, `MaxKeyFrameIntervalDuration = 2`, `ExpectedFrameRate = fps`, `AverageBitRate` from `setVideoConfig` (default 15 Mbps HEVC at 1440p60).
- The IOSurface-backed `CVPixelBuffer` from ScreenCaptureKit goes straight into the encoder: no copies, no `CIImage`, no `CGImage`.
- `requestKeyframe` sets `kVTEncodeFrameOptionKey_ForceKeyFrame` on the next frame.
- Adaptive bitrate: if `stats` reports loss above 2% for 3 s, cut the bitrate by 25%. If loss stays at 0% for 10 s, raise it by 10%, up to the configured cap.

**3. Send (Network.framework)**

- `Packetizer` in StudioKit splits each access unit into fragments of at most 1,200 bytes with the shared header and sends them on the UDP `NWConnection`.
- Sending happens on one serial queue. If more than 2 frames are queued, the oldest non-key frame is dropped (newest wins, never buffer).

**4. Audio**

- System audio from the same `SCStream` (48 kHz) is encoded to AAC-LC with `AVAudioConverter` in 1,024-sample frames and sent as kind 2.

**5. Input events**

- Clicks: `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])` plus a local monitor. Coordinates are converted to 0–1 in the captured source's space (display or window frame). Clicks outside the captured area are ignored.
- Cursor: sampled at 60 Hz from `NSEvent.mouseLocation`. Sent only when it moves, plus `cursorImage` when `NSCursor.currentSystem` changes.
- Caret (optional, behind a setting): the Accessibility API (`AXUIElement`, focused element, `kAXSelectedTextRangeAttribute` bounds) at 10 Hz. Needs Accessibility permission, so it is off by default.

**6. Menu-bar UI**

- Status (idle, connected to \<iPad name>, streaming), current source, measured round-trip, bitrate.
- Buttons: Pause / Resume, Privacy (black frame), Quit.
- Permission onboarding for Screen Recording, plus Accessibility if caret follow is on.

## iPad studio (Panda Stream)

Panda Stream does all the heavy work: it decodes the Mac feed, captures the DJI, composites scenes in Metal at a fixed frame rate, and publishes to RTMPS. The program output is 1080p30 by default (1080p60 optional), while the Mac feed arrives at up to 1440p so zoomed text stays sharp.

**1. Sources (one protocol, many inputs)**

Every input conforms to `VideoSource`: `id`, `latestFrame() -> (CVPixelBuffer, ptsMicros)?`, `aspect`, `state`. The compositor always pulls the newest frame and never waits for one.

- `MacScreenSource`: StudioKit receiver → `VTDecompressionSession` (`RealTime = true`, output `420v` IOSurface buffers) → a one-slot "latest frame" box.
- `CameraSource` (DJI Pocket 4): `AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)`; `AVCaptureSession` + `AVCaptureVideoDataOutput` with `alwaysDiscardsLateVideoFrames = true`, `420v`. Pick the 1920×1080 format at 30 fps. Handle hot-plug through `AVCaptureDevice.wasConnected/wasDisconnected` notifications.
- `ImageSource`, `TextSource`, `ColorSource`: static layers (logo, lower third, "be right back").
- `WebSource` (milestone 5): an offscreen `WKWebView` snapshotted at 10 fps for chat and alert overlays.

**2. Compositor (Metal)**

- A `CVMetalTextureCache` wraps each pixel buffer as Y and CbCr textures without copying. One fragment shader converts YUV to RGB and samples with a crop rect, so zoom and crop are free.
- Scene graph: `Scene` → ordered `Layer`s. Each layer has a source, a destination rect (0–1), a crop rect, opacity, corner radius, and an optional border or shadow. Scenes are stored as JSON with `Codable`.
- Built-in scenes: Screen only; Screen + camera picture-in-picture (bottom right, 22% width, rounded); Camera only; Side by side; Privacy / BRB.
- Render loop: `CADisplayLink` at the program frame rate. Each tick renders the program scene into a `CVPixelBuffer` from a `CVPixelBufferPool` (1920×1080, `420v` for the encoder), and the preview scene into an `MTKView`.
- Scene changes: cut, or a 300 ms crossfade done in the shader.

**3. Auto-zoom and cursor**

- The `ZoomAnimator` owns the Mac layer's crop rect. On `click`: target zoom 1.8× centred on the click, clamped to the source edges, animated with a critically damped spring (about 350 ms).
- While zoomed, the crop follows the cursor with a dead zone (the crop moves only when the cursor leaves the middle 60%). After 2.5 s without clicks or typing it eases back to 1×.
- Each event is applied when the displayed Mac frame's `ptsMicros` reaches the event's `ptsMicros`, so the zoom starts on the frame where the click happened.
- The cursor sprite from `cursorImage` is drawn at the smoothed position, scaled 1.5×, on top of the Mac layer inside the same crop transform. A short ring pulse marks each click.
- Settings: zoom on/off, zoom level, follow on/off, caret follow on/off.

**4. Audio**

- `AVAudioEngine`: DJI mic (USB audio from the same external device) + Mac system audio (decoded AAC fed into an `AVAudioPlayerNode`).
- A per-input gain, a mute, a level meter, and a sync offset slider (−200 to +200 ms) to fix lip-sync against the camera.
- The mixed output is tapped at 48 kHz stereo and passed to the publisher.

**5. Output (RTMPS via HaishinKit)**

- `RTMPConnection` + `RTMPStream`. Composited frames are wrapped as `CMSampleBuffer`s and appended to the stream; HaishinKit encodes H.264 + AAC with VideoToolbox.
- Defaults: H.264 High, 1080p30, 6 Mbps CBR, keyframe every 2 s, AAC 160 kbps. These match Twitch's ingest guidance; YouTube accepts the same.
- Stream keys are stored in the Keychain. URLs are per-platform presets (Twitch `rtmps://live.twitch.tv/app`, YouTube `rtmps://a.rtmps.youtube.com/live2`) plus a custom field.
- Auto-reconnect with backoff (1, 2, 4, 8 s, then every 10 s). Show the dropped-frame count and outgoing bitrate.
- A local backup recording with `AVAssetWriter` is optional (off by default).

**6. UI (SwiftUI)**

- Top half: Preview | Program monitors. Bottom: scene buttons (large, one tap = cut, long press = edit), source health chips (Mac: fps, latency, loss; Camera: fps), audio meters.
- Go Live / End button with a confirmation; a timer and a status bar (bitrate, CPU-temperature warning from `ProcessInfo.thermalState`).
- Mac controls panel: source picker, privacy toggle, quality preset, zoom settings.
- `UIApplication.shared.isIdleTimerDisabled = true` while live. The app must stay in the foreground while live; show a warning if it is about to go to the background.

## Milestones

The build order goes iPad-first. M1 proves the camera and RTMPS path with no Mac involved, so the riskiest hardware questions are answered before any protocol work. Each milestone ends with a working, demoable build and passing tests.

**M0: Spikes (answer before M1)**

- [ ] The DJI Pocket 4 in webcam mode appears in `DiscoverySession(.external)` on the iPad Pro M4 and delivers 1080p30 frames
- [ ] HaishinKit publishes a test pattern to a Twitch RTMPS URL from the iPad
- [ ] The DJI's microphone shows up as an audio input on the iPad

**M1: Camera-only stream (iPad)**

- [ ] Workspace, StudioKit package and both app targets build in CI (`xcodebuild` for macOS and the iPad simulator)
- [ ] The DJI camera feeds the Metal compositor; the preview shows it in an `MTKView`
- [ ] Go Live publishes 1080p30 H.264 + AAC to Twitch; a 10-minute stream shows 0 dropped frames
- [ ] Stream key stored in the Keychain; reconnect works after turning Wi-Fi off for 10 s

**M2: Mac screen to iPad**

- [ ] StudioKit framing + reassembly with unit tests (fragment loss, reordering, duplicate packets, version mismatch)
- [ ] `FakeSender` CLI sends a moving test pattern that the iPad shows
- [ ] Panda Stream Sender captures the display, encodes HEVC and sends; the iPad shows it in the preview
- [ ] Bonjour discovery connects with no IP typed; reconnects after either app restarts
- [ ] Measured glass-to-preview latency ≤ 80 ms on the home network; Mac sender inside its RAM/CPU budget in Activity Monitor

**M3: Studio scenes and control**

- [ ] Five built-in scenes with cut and crossfade; scenes saved to and loaded from JSON
- [ ] Source picker on the iPad switches display / window / excluded apps on the Mac
- [ ] Privacy button blanks the Mac feed within 1 frame of the command arriving
- [ ] Audio mix of DJI mic + Mac system audio with meters and a sync offset
- [ ] Adaptive bitrate reacts to induced packet loss (Network Link Conditioner)

**M4: Auto-zoom and cursor**

- [ ] Click on the Mac → the program output zooms to the click point on the frame where the click happened
- [ ] Follow-cursor with a dead zone; zoom-out after 2.5 s idle
- [ ] Redrawn cursor matches the Mac cursor shape, with a click pulse
- [ ] Optional caret follow behind a setting and an Accessibility permission prompt

**M5: Polish**

- [ ] `WebSource` for chat and alert overlays
- [ ] Thermal and network health warnings; a 3-hour soak test passes
- [ ] Optional local backup recording
- [ ] README with setup steps for both apps

## Risks and rules for the coding agent

**Known risks**

| Risk | Impact | Fallback |
| --- | --- | --- |
| DJI Pocket 4 not recognised as a UVC camera by iPadOS (one iPad UVC app lists the Pocket 3 as unsupported) | No camera on iPad | DJI Mimo Wi-Fi livestream into a small RTMP ingest on the iPad, or the iPad's own camera |
| Wi-Fi interference raises loss and latency | Stutter, late zoom | Peer-to-peer (AWDL) link, adaptive bitrate, lower fps preset |
| iPadOS stops the camera or network when the app leaves the foreground | Stream breaks | Keep the app in front while live; warn before backgrounding |
| Thermal throttling during long streams | Dropped frames | 1080p30 default, thermal-state warning, lower bitrate preset |
| HaishinKit API changes between major versions | Build breaks | Pin an exact version in `Package.resolved` |

**Rules for the agent**

1. Work milestone by milestone, in order. Do not start M(n+1) until every box in M(n) is checked and the demo works. Run M0 spikes first and report results before writing M1.
2. The protocol lives only in `StudioKit/StudioProtocol`. Any change bumps `version` and updates the tables in this brief.
3. Hot paths (capture, encode, decode, render) never copy pixel buffers, never convert through `CGImage`/`UIImage`/`CIImage`, and never allocate per frame. Use pixel-buffer pools and texture caches.
4. Newest frame wins everywhere. No queue may hold more than 3 video frames.
5. Use Swift concurrency for control and UI. Keep media callbacks on dedicated serial `DispatchQueue`s, and mark types `Sendable` correctly; no data races under strict concurrency.
6. No third-party dependencies beyond HaishinKit without asking first.
7. Every StudioKit component has unit tests. Media components get a test harness: `FakeSender` and a loopback mode that runs sender and receiver in one process.
8. Log with `os.Logger` (subsystem per app, categories per component). Add signposts around encode, decode and render for Instruments.
9. Never commit stream keys or signing settings. Keys go in the Keychain; signing comes from a local `.xcconfig` that is git-ignored.
10. When something in this brief is unclear or proves wrong on real hardware, stop and write down the question rather than guessing.

## Latency and performance targets

The goal is under 80 ms from a Mac screen change to the iPad preview, and under 20 ms from a control tap to the Mac acting on it. Viewers will still see 2–5 s of platform delay; these targets are for the operator's preview and controls.

| Stage | Target (ms) | How |
| --- | --- | --- |
| Screen capture | ≤ 17 | SCStream at 60 fps, queueDepth 3 |
| Hardware encode | ≤ 8 | Low-latency rate control, no B-frames |
| Wi-Fi transfer | ≤ 15 | UDP, 1,200-byte datagrams, interactiveVideo class |
| Reassembly + decode | ≤ 10 | RealTime decode, newest frame wins |
| Composite + display | ≤ 17 | One display-link tick |
| **Glass to preview** | **≤ 80** | Sum, measured with `ping` offset + an on-screen timestamp test |
| Control command | ≤ 20 | TCP with noDelay on LAN |

**Resource budgets**

- Mac sender: RAM ≤ 250 MB, CPU ≤ 10% on one core at 1440p60, GPU ≤ 10%.
- iPad studio: sustained 1080p30 output for 3 hours without `thermalState` reaching `.serious`; 0 dropped program frames in a 30-minute test.

## As-built amendments (protocol v1)

These changes to the tables above are part of protocol version 1, as rule 2 requires.

**Security (new).** The brief's protocol had no authentication. Anyone on the LAN could have pulled the screen. v1 adds:

| type | Direction | Payload | Purpose |
| --- | --- | --- | --- |
| `hello` | iPad → Mac | version, device name, Ed25519 identity key, SHA-256 commitment to its ephemeral key | Starts the handshake |
| `helloAck` | Mac → iPad | version, device name, identity key, X25519 ephemeral key, nonce, signature | Mac proves its identity |
| `auth` | iPad → Mac | ephemeral key, nonce, signature | iPad reveals its key and proves its identity |
| `pairing` | Mac → iPad | `trusted` / `awaitingApproval` / `approved` / `denied` | First-time pairing state |
| `sessionReady` | Mac → iPad | UDP media port, display size + scale | Sent only after the iPad is authorised |
| `senderState` | Mac → iPad | idle / streaming / paused / privacy / permissionMissing | UI status |

- After `auth`, every control message is sent as `ciphertext ‖ tag` (ChaCha20-Poly1305, counter nonce, one key per direction). Before it, only the three handshake messages are accepted.
- Every media payload is encrypted, with the 24-byte header as associated data. The nonce is `kind ‖ frameSeq ‖ fragIndex`, and the 16-byte tag counts toward the 1,200-byte payload.
- Media kind `3 = bind`: an encrypted datagram from the iPad that ties its UDP flow to the session. It must come from the control connection's host.
- Header flag bit 2 = HEVC (cleared = H.264).
- Only `_studiodesk-ctl._tcp` is advertised. The UDP port is sent inside the encrypted session, so `_studiodesk._udp` is no longer used.
- `caret` is not implemented. It needs the Accessibility API, which the Mac App Store sandbox does not allow for reading other apps.

**Program pixel format.** The compositor renders BGRA IOSurfaces. VideoToolbox converts them to YUV in hardware inside HaishinKit's encoder.

## As-built amendments (protocol v2)

v2 sends the Mac's camera and microphone to the iPad as separate encrypted streams, so the iPad stays the one place where everything is mixed. A v1 build and a v2 build refuse to talk to each other.

| Media kind | Stream |
| --- | --- |
| 1 | Mac screen (video) |
| 2 | Mac system audio (AAC) |
| 3 | UDP bind (iPad → Mac) |
| **4** | **Mac camera (HEVC 1080p30, 6 Mbps)**: built-in camera, a USB webcam such as a DJI Osmo Pocket, or an iPhone via Continuity Camera |
| **5** | **Mac microphone (AAC)** |

- `frameSeq` counts per kind, and the AEAD nonce includes the kind, so the streams never share a nonce.
- Each video stream is reassembled, loss-tracked and keyframe-recovered on its own. Losing camera frames never stalls the screen.

| type | Direction | Payload | Purpose |
| --- | --- | --- | --- |
| `requestKeyframe` | iPad → Mac | media kind | Keyframe for one stream (was: no payload) |
| `listDevices` / `devices` | iPad ↔ Mac | cameras and microphones (id, name, built-in / external / continuity) | Device pickers on the iPad |
| `setCamera` / `setMicrophone` | iPad → Mac | device id, or none = off | Mac capture starts only for a chosen device, while the iPad streams, outside privacy mode |
| `setSystemAudio` | iPad → Mac | on/off (default on) | Off stops ScreenCaptureKit audio capture on the Mac |
| `sources` | Mac → iPad | + optional JPEG thumbnail per display/window (≤ 24 KB) | Thumbnails in the source picker |

The Mac sandbox now also has the camera and audio-input entitlements, each with a usage description.
