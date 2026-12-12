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

> **Try it on iPad with TestFlight:** <https://testflight.apple.com/join/Yv1tAyzA>
>
> 1. Install [TestFlight](https://apps.apple.com/app/testflight/id899247664) from the App Store.
> 2. Open the link on the iPad, tap **Accept**, then **Install**.
> 3. On the Mac, install `Panda-Stream-Sender-<version>.dmg` from the [latest release](https://github.com/proSamik/panda-stream/releases/latest), open it and pair.
>
> Until Apple approves the beta build (usually within a day), the link says the beta isn't accepting testers yet.

> Want to mirror and control your iPhone or iPad from the Mac instead? See [Mirror Howl](https://github.com/proSamik/mirror-howl).

![Panda Stream architecture: the Mac captures and encrypts, the iPad decodes, composites and streams over RTMPS](docs/images/architecture.png)

<sub>Diagram source: [docs/images/architecture.excalidraw](docs/images/architecture.excalidraw). Open it at excalidraw.com to edit.</sub>

### Screenshots

<table>
  <tr>
    <td align="center"><img src="docs/images/01-mac-sender.png" height="360" alt="Panda Stream Sender on the Mac in Light mode: streaming to the iPad, Screen Recording allowed, one trusted iPad, Appearance set to Light"><br><sub><b>1.</b> Panda Stream Sender runs on the Mac.</sub></td>
    <td align="center"><img src="docs/images/02-pairing.png" height="360" alt="The Mac asks whether the iPad may see the screen and shows a six-digit pairing code to compare with the iPad"><br><sub><b>2.</b> Pair once: allow the iPad if both show the same code.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/03-ipad-studio.png" height="360" alt="Panda Stream on iPad: the Mac screen and camera on the left, the Stream Preview with the camera bubble on the right, scene buttons below"><br><sub><b>3.</b> The iPad studio: inputs on the left, the Stream Preview on the right.</sub></td>
    <td align="center"><img src="docs/images/04-scenes.png" height="360" alt="The Side by Side scene: the Mac screen and the camera next to each other in the Stream Preview"><br><sub><b>4.</b> Scenes: Screen, Screen + Cam, Camera, Side by Side, Be Right Back.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/05-settings.png" height="360" alt="Settings on the iPad: stream key kept in the Keychain, the destination server and the connected Mac"><br><sub><b>5.</b> Settings: stream destination and Mac options.</sub></td>
    <td align="center"><img src="docs/images/06-live.png" height="360" alt="Live: the timer, bitrate and dropped frames next to the End button, and a red Stream Preview"><br><sub><b>6.</b> Live, with the timer, bitrate and dropped frames.</sub></td>
  </tr>
</table>

<sub>Real screenshots from an iPad Pro M4 and a MacBook Air M2, in Light mode (both apps follow the system or your Appearance setting). The person on camera is an AI-generated stand-in, sent through OBS's virtual camera. The test stream went to a local server.</sub>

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
| Output | | 6, 10 or 15 Mbps video (set in Settings, Destination), **0 dropped frames**; measured 6.00, 10.01 and 15.01 Mbps |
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

## Download

Every [release](https://github.com/proSamik/panda-stream/releases/latest) carries ready-made files, so you don't
have to build anything. Check them against the release's `SHA256SUMS.txt` file if you like
(`shasum -a 256 <file>`).

| File | What it is |
| --- | --- |
| `Panda-Stream-Sender-<version>.dmg` | The Mac app. Signed with Developer ID and notarized by Apple. |
| `Panda-Stream-<version>-sideload.ipa` | The iPad app, unsigned, for Sideloadly or AltStore to sign with your own Apple ID. |
| `Panda-Stream-<version>-SHA256SUMS.txt` | SHA-256 checksums of the two files above. |

### Mac: Panda Stream Sender

1. Download the `.dmg` from the [latest release](https://github.com/proSamik/panda-stream/releases/latest) and open it.
2. Drag **Panda Stream Sender** onto **Applications**, then open it from Applications. It lives in the menu bar.
3. Allow **Screen Recording** when macOS asks (System Settings > Privacy & Security > Screen Recording), then quit and
   reopen the app.

Needs macOS 14 or later on a Mac with Apple silicon. If you used a copy you built yourself before, turn its Screen
Recording switch off and on again: macOS treats a differently signed copy as a new app.

**Upgrading from 1.1.1 or earlier:** from 1.2.0 the apps have new bundle IDs (`com.prosamik.pandastream` on the iPad,
`com.prosamik.pandastream.sender` on the Mac), so they install as new apps. Allow Screen Recording again, pair the
iPad with the Mac again once, enter your stream key again, and then delete the old copies.

### iPad: TestFlight (easiest)

Panda Stream is in public beta on TestFlight: **<https://testflight.apple.com/join/Yv1tAyzA>**. Every TestFlight
build first goes through Apple's beta review, which usually takes a day, so until the first build is approved the
link says the beta isn't accepting testers yet. Install TestFlight from the App Store, open the link on the iPad and
tap **Accept**, then **Install**.
TestFlight builds stop working after 90 days; a newer build replaces them.

### iPad: sideload the IPA

Use this if you prefer not to use TestFlight. You sign the app with your own Apple ID using
[Sideloadly](https://sideloadly.io) (Mac or Windows) or [AltStore](https://altstore.io).

1. Download `Panda-Stream-<version>-sideload.ipa` from the [latest release](https://github.com/proSamik/panda-stream/releases/latest).
2. Connect the iPad with a cable, unlock it and tap **Trust**.
3. **Sideloadly:** drop the IPA on the window, enter your Apple ID, then click **Start**. **AltStore:** install AltServer
   and AltStore first (see their guide), then in AltStore on the iPad tap **My Apps > +** and pick the IPA.
4. On the iPad, turn on **Developer Mode** (Settings > Privacy & Security > Developer Mode, then restart) and trust
   your Apple ID (Settings > General > VPN & Device Management).

What to expect:

- **Free Apple ID: the app stops opening after 7 days.** Sign it again with the same Apple ID before then
  (Sideloadly: run it again; AltStore: tap **Refresh**, or let AltServer refresh it over Wi-Fi). Your settings stay.
  A free Apple ID can also have only 3 sideloaded apps at a time. A paid developer account signs for a year.
- **The bundle ID may change.** The official ID `com.prosamik.pandastream` belongs to this project's developer account,
  so your tool may need a different one (AltStore adds your team ID by itself; in Sideloadly, set a new bundle ID in
  Advanced Options if it reports the ID is unavailable). The app works the same under another ID.
- **Keychain items belong to the signer.** The stream key and the Mac pairing are kept in the Keychain under your
  signing team. Re-signing with the same Apple ID keeps them. If you switch Apple ID or tool, enter the stream key
  again and pair with the Mac again (remove the old iPad in Panda Stream Sender first).
- **YouTube sign-in may not work** in a re-signed build. It uses your own Google OAuth client (see
  [YouTube sign-in with your own Google client](#youtube-sign-in-with-your-own-google-client)); create that client for
  the bundle ID your copy ends up with. Streaming with a stream key always works: paste your YouTube or Twitch stream
  key in Settings.
- Everything else (the Mac link, a USB webcam, scenes, live chat, RTMPS streaming) works the same as the official build.

You can also build and install it yourself with the scripts below.

## Run it yourself

Panda Stream is free to build from source. Three scripts do the work.

**Supported:** Panda Stream Sender runs on macOS 14 or later on a Mac with Apple silicon (M1 or later). Panda Stream
runs on iPadOS 17 or later; an iPad Pro with USB-C is recommended so you can plug in a webcam (tested on an iPad Pro 11-inch M4).

### What you need

- **A Mac with Apple silicon** and **Xcode 26 or later** (free on the Mac App Store). Open Xcode once after installing.
- **An Apple ID signed in to Xcode** (Xcode > Settings > Accounts). Either kind works:
  - **Free Personal Team:** costs nothing. Both apps build and run, but the iPad app stops opening after 7 days.
    Run the iPad script again to refresh it.
  - **Apple Developer Program ($99 a year):** builds keep working for a year.
- **An iPad** with iPadOS 17 or later, connected to the Mac with a cable the first time.

### One-time setup

```sh
git clone https://github.com/proSamik/panda-stream.git && cd panda-stream
scripts/setup.sh
```

The setup script checks Xcode and asks for two things:

- **Team ID:** 10 letters and digits from Xcode > Settings > Accounts (or developer.apple.com under Membership).
- **Bundle ID prefix:** a name that makes your copy unique, like `com.yourname`. Your apps become `com.yourname.pandastream` (iPad) and `com.yourname.pandastream.sender` (Mac).

It saves them in `Config/Signing.local.xcconfig`, which git ignores, so they are never committed.

**Optional extras.** Everything streams without these. The script also creates `Config/Secrets.local.xcconfig`, where you
can pre-fill details so you don't have to type them on the iPad. You can also enter all of them later in the iPad app's Settings.

| Setting | What it does | Without it |
| --- | --- | --- |
| `STUDIODESK_YOUTUBE_STREAM_KEY` | Your YouTube stream key, copied into the iPad Keychain on first launch | Paste the key in Settings |
| `STUDIODESK_TWITCH_CHANNEL` | Shows your Twitch chat on the iPad (no key needed) | No Twitch chat panel |
| `STUDIODESK_YOUTUBE_HANDLE` and `STUDIODESK_YOUTUBE_API_KEY` | Show your YouTube live chat, using your own Google Cloud API key | No YouTube chat |
| `STUDIODESK_GOOGLE_CLIENT_ID` | A default Google OAuth client for YouTube sign-in in your own builds (see below) | Enter your client in Settings, or create the event in YouTube Studio yourself |

Never commit this file.

### Install the apps

```sh
scripts/install-mac.sh             # builds Panda Stream Sender and installs it in /Applications
scripts/install-ipad.sh            # builds Panda Stream and installs it on your connected iPad
scripts/install-ipad.sh <UDID>     # pick one iPad if several are connected (run without it to list them)
```

The first time on an iPad, turn on **Developer Mode** (Settings > Privacy & Security > Developer Mode, then restart).
With a free Personal Team, also trust yourself in Settings > General > VPN & Device Management. The script explains
both steps if it needs them. On the Mac, allow **Screen Recording** when asked.

### Use it

1. Open Panda Stream Sender on the Mac and Panda Stream on the iPad, on the same Wi-Fi.
2. On the iPad, tap **Mac** and choose your Mac. Check the code matches on both screens, then tap **Codes Match** on the iPad and **Allow** on the Mac.
3. Plug in the webcam (USB-C). In **Settings**, choose Twitch or YouTube and paste your stream key. The key is stored in the Keychain.
4. Tap scene buttons to cut, and **Go Live** when ready.

Prefer Xcode? Open `StudioDesk.xcworkspace` and run the **StudioSender** scheme (Mac) or the **StudioDesk** scheme (iPad).

### YouTube sign-in with your own Google client

You never need this to stream: a stream key is enough. Signing in to YouTube lets **Go Live** create your live event
(title and visibility from Settings), check your stream key, show "LIVE" only once YouTube receives your video, and end
the event. Panda Stream has no server of its own, so sign-in uses your own free Google OAuth client:

1. In the [Google Cloud console](https://console.cloud.google.com/), create a project (any name).
2. In **APIs & Services > Library**, enable **YouTube Data API v3**.
3. In **Google Auth Platform** (OAuth consent screen), choose **External**, fill in the app name and your email, and
   add your own Google account under **Test users**.
4. In **Credentials**, create an **OAuth client ID** of type **iOS**. Use the bundle ID of the iPad app you run:
   `com.prosamik.pandastream` for the official builds, or your own prefix (for example `com.yourname.pandastream`) for
   your builds and re-signed copies.
5. Copy the client ID (it ends in `.apps.googleusercontent.com`).
6. On the iPad: **Settings > YouTube account > Your Google OAuth client**, paste the client ID, tap **Save Client**,
   then **Sign in with Google**. iOS clients have no client secret, so leave that field empty. If you use a client type
   that has one, paste it too; it is sent only to Google's token endpoint.

The client ID and secret, and your sign-in, stay in the iPad's Keychain and are sent only to Google. Sign-in uses
Google's standard flow for installed apps (authorization code with PKCE) in Apple's secure sign-in sheet. While your
consent screen is in testing, Google asks you to sign in again every 7 days. For your own builds you can also put the
client ID in `Config/Secrets.local.xcconfig` as `STUDIODESK_GOOGLE_CLIENT_ID`; a client entered in Settings takes priority.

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
| `scripts/release-assets.sh` | Maintainers: builds the release DMG, sideload IPA and TestFlight build and attaches them to the GitHub release. Build numbers are plain counters (`CURRENT_PROJECT_VERSION`) in each Xcode project; the script raises them after each App Store Connect upload |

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

**[Mirror Howl](https://github.com/proSamik/mirror-howl)** mirrors your iPhone or iPad to your Mac over a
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
