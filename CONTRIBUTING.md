# Contributing to Panda Stream

Thanks for helping! Please read this before opening a pull request.

## Licence of contributions

Panda Stream is licensed under the **GNU AGPL-3.0**. By submitting a contribution you agree that:

1. your contribution is licensed to everyone under AGPL-3.0, and
2. you also grant the project maintainer (Samik Choudhury) a perpetual, irrevocable,
   worldwide, royalty-free licence to distribute your contribution as part of the official
   Panda Stream and Panda Stream Sender builds on Apple's App Store under Apple's standard terms.

The second point exists because App Store distribution terms are not fully compatible with
the AGPL. Without it, the official apps could not ship your code. Your code stays open under
the AGPL for everyone else.

Sign off every commit (`git commit -s`) to certify the
[Developer Certificate of Origin](https://developercertificate.org).

## Ground rules

- **One logical change per commit.** In this repo that usually means one file per commit,
  so every file's history shows its own iterations and any step can be rolled back.
- **The wire protocol lives only in `Packages/StudioKit/Sources/StudioProtocol`.** Any change
  must bump `ProtocolConstants.version` and update `docs/BRIEF.md`.
- **No new dependencies** beyond HaishinKit without discussing them in an issue first.
- **Hot paths** (capture, encode, decode, render) never copy pixel buffers, never go through
  `CGImage`/`UIImage`/`CIImage`, and never allocate per frame.
- **Swift 6 strict concurrency, zero warnings.** Media work runs on dedicated serial queues;
  UI work runs on the main actor.
- **Security changes** need tests that try to break them. See `SECURITY.md`.
- Keep code DRY. If you copy a block, it probably belongs in StudioKit.

## Running the tests

```sh
# Shared package: protocol, security, transport, codecs, loopback pipeline
swift test --package-path Packages/StudioKit

# macOS sender: unit + UI tests
xcodebuild -workspace StudioDesk.xcworkspace -scheme StudioSender -destination 'platform=macOS' test

# iPad studio: unit + UI tests (simulator)
xcodebuild -workspace StudioDesk.xcworkspace -scheme StudioDesk \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' test
```

Everything must pass before a stage or pull request is merged.
