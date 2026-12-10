# Security Policy

Panda Stream streams your Mac's screen to your iPad. We treat that as sensitive data.

## Reporting a vulnerability

Please **do not open a public issue** for security problems. Use GitHub's
*Report a vulnerability* button (private security advisories) on this repository.
You will get a reply within 7 days. Please give us 90 days to fix it before you disclose it.

## Threat model

| Threat | Mitigation |
| --- | --- |
| Someone on the same Wi-Fi tries to view your screen | The Mac sends nothing until an iPad has paired. The first time, the Mac user compares a 6-digit code and clicks **Allow**, and the iPad user confirms the same code. |
| Man-in-the-middle during pairing | A signed X25519 key exchange. The iPad commits to its ephemeral key before it sees the Mac's. The pairing code is derived from the whole transcript, so an attacker cannot grind keys to make the two codes match. Each attempt has a 1 in 10⁶ chance. |
| Eavesdropping on control or media traffic | Every control message and media datagram is encrypted with ChaCha20-Poly1305 using fresh per-session keys, one key per direction (forward secrecy). |
| Replayed, reordered or forged packets | Control: implicit counter nonces, so any change closes the connection. Media: the header is authenticated data, and stale or duplicate sequence numbers are dropped. |
| Hijacking the UDP media flow | The UDP bind must be encrypted with the session key, must come from the same host as the control connection, and must be newer than the last bind. |
| Resource exhaustion | Control messages are capped at 1 MiB and frames at 4,000 fragments. At most 3 frames are in flight, 4 connections can be mid-handshake, and handshakes time out after 10 s. |
| Plain-text commands from a rogue client | Before the handshake, only handshake messages are accepted. After it, only encrypted ones. |
| Stream key leakage | Keys are kept only in the iPad's Keychain (`ThisDeviceOnly`, never synced). They are never logged or written to files, and RTMPS is the default. The app warns about plain `rtmp://` and refuses URLs that contain credentials. |
| Input snooping | The Mac reads mouse clicks and cursor position only, never keystrokes. Clicks and cursor position are sent only while capturing, only inside the captured area, and never in privacy mode. |

The implementation is in `Packages/StudioKit/Sources/StudioSecurity` and is covered by
tests that try forged signatures, swapped keys, broken commitments, replays, tampering
and cross-session packets.

## Platform hardening

- **macOS:** App Sandbox with network client/server entitlements only, plus Hardened Runtime. No Accessibility permission is needed.
- **iPadOS:** Camera, Microphone and Local Network access, each with a purpose string.
- **Both apps:** privacy manifests declare no tracking and no collected data. Neither app has analytics, accounts or third-party SDKs; HaishinKit is used for RTMP only.
