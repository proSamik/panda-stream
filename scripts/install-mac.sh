#!/usr/bin/env bash
#
# Builds Panda Stream Sender (Release, signed with your team), installs it to
# /Applications/Panda Stream Sender.app and opens it.
#
# Usage: scripts/install-mac.sh
# Run scripts/setup.sh once first. Set DERIVED_DATA to choose the build folder.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Panda Stream Sender"
DEST="/Applications/$APP_NAME.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

fail() { printf 'Error: %s\n' "$1" >&2; exit 1; }
info() { printf '%s\n' "$1"; }

[[ -f "$ROOT/Config/Signing.local.xcconfig" ]] || fail "no signing config yet. Run scripts/setup.sh first."
command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found. Run scripts/setup.sh first."
[[ -w /Applications ]] || fail "you cannot write to /Applications. Use an administrator account."

if [[ -n "${DERIVED_DATA:-}" ]]; then
  DD="$DERIVED_DATA"; own_dd=false
else
  DD="$(mktemp -d "${TMPDIR:-/tmp}/panda-stream-build.XXXXXX")"; own_dd=true
fi
PRODUCTS="$DD/Build/Products"
cleanup() {
  if [[ "$own_dd" == true ]]; then rm -rf "$DD"; else rm -rf "$PRODUCTS"; fi
}
trap cleanup EXIT

# 1. Build ------------------------------------------------------------------------------
info "Building $APP_NAME (this takes a few minutes the first time)..."
log="$DD/build-mac.log"
mkdir -p "$DD"
if ! xcodebuild -workspace "$ROOT/StudioDesk.xcworkspace" -scheme StudioSender \
      -configuration Release -destination 'generic/platform=macOS' \
      -derivedDataPath "$DD" -allowProvisioningUpdates build >"$log" 2>&1; then
  grep -E 'error:|requires a development team|No Account|No profiles' "$log" | sort -u | head -n 15 >&2 || true
  tail -n 5 "$log" >&2
  fail "the build failed (see above). Check your Team ID in Config/Signing.local.xcconfig and that your Apple ID is signed in under Xcode > Settings > Accounts."
fi
BUILT="$PRODUCTS/Release/$APP_NAME.app"
[[ -d "$BUILT" ]] || fail "build finished but $BUILT is missing."
codesign --verify --deep --strict "$BUILT" || fail "the built app's signature is not valid."

# 2. Quit the running copy --------------------------------------------------------------
if pgrep -x "$APP_NAME" >/dev/null; then
  info "Quitting the running $APP_NAME..."
  osascript -e "tell application \"$APP_NAME\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.5; done
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 1
fi

# 3. Install a single copy --------------------------------------------------------------
info "Installing to $DEST..."
rm -rf "$DEST"
ditto "$BUILT" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

# Forget every other registered copy (build folders, old installs) so Launch Services,
# Spotlight and the permission prompts only ever see the one in /Applications.
"$LSREGISTER" -u "$BUILT" 2>/dev/null || true
rm -rf "$PRODUCTS"
"$LSREGISTER" -dump 2>/dev/null \
  | sed -nE "s|^path:[[:space:]]+(.*/$APP_NAME\.app)( \(0x[0-9a-f]+\))?$|\1|p" | sort -u \
  | while IFS= read -r stale; do
      if [[ "$stale" == "$DEST" ]]; then continue; fi
      info "Unregistering stale copy: $stale"
      "$LSREGISTER" -u "$stale" 2>/dev/null || true
    done
"$LSREGISTER" -f "$DEST"

# 4. Launch -----------------------------------------------------------------------------
open "$DEST"
info ""
info "Installed and opened $DEST."
info "It lives in the menu bar. On first use, allow Screen Recording in System Settings >"
info "Privacy & Security, then quit and reopen it. If an older build was signed differently,"
info "turn its Screen Recording switch off and on again."
