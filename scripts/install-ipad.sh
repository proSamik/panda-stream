#!/usr/bin/env bash
#
# Builds Panda Stream for iPad (Release, signed with your team), installs it on a connected
# iPad and opens it.
#
# Usage: scripts/install-ipad.sh [UDID]
#   With no UDID it lists your iPads and uses the only one, if there is exactly one.
# Run scripts/setup.sh once first. Set DERIVED_DATA to choose the build folder.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() { printf 'Error: %s\n' "$1" >&2; exit 1; }
info() { printf '%s\n' "$1"; }

first_run_help() {
  cat >&2 <<'HELP'

First time on this iPad? Two one-time steps:
  1. Developer Mode: Settings > Privacy & Security > Developer Mode > On. The iPad restarts;
     unlock it and tap Turn On. (The option appears after Xcode or this script has seen the iPad.)
  2. Trust the developer (free Personal Team only): Settings > General > VPN & Device Management,
     tap your Apple ID under Developer App, then Trust.
Then run this script again. Keep the iPad unlocked while it installs.
HELP
}

[[ -f "$ROOT/Config/Signing.local.xcconfig" ]] || fail "no signing config yet. Run scripts/setup.sh first."
command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found. Run scripts/setup.sh first."

if [[ -n "${DERIVED_DATA:-}" ]]; then
  DD="$DERIVED_DATA"; own_dd=false
else
  DD="$(mktemp -d "${TMPDIR:-/tmp}/panda-stream-build.XXXXXX")"; own_dd=true
fi
PRODUCTS="$DD/Build/Products"
mkdir -p "$DD"
DEVICES_JSON="$DD/devices.json"
cleanup() {
  rm -f "$DEVICES_JSON"
  if [[ "$own_dd" == true ]]; then rm -rf "$DD"; else rm -rf "$PRODUCTS"; fi
}
trap cleanup EXIT

# 1. Pick the iPad ----------------------------------------------------------------------
xcrun devicectl list devices --json-output "$DEVICES_JSON" >/dev/null 2>&1 \
  || fail "could not list devices. Open Xcode once so it can finish installing its components."
field() { plutil -extract "result.devices.$1.$2" raw -o - "$DEVICES_JSON" 2>/dev/null || true; }

count="$(plutil -extract result.devices raw -o - "$DEVICES_JSON" 2>/dev/null || echo 0)"
ipads=()
for ((i = 0; i < count; i++)); do
  [[ "$(field "$i" hardwareProperties.deviceType)" == "iPad" ]] || continue
  [[ "$(field "$i" hardwareProperties.reality)" == "physical" ]] || continue
  ipads+=("$i")
done

udid="${1:-}"
if [[ -z "$udid" ]]; then
  if (( ${#ipads[@]} == 0 )); then
    info "No iPad found. Connect it with a USB-C cable, unlock it and tap Trust when it asks."
    exit 1
  fi
  info "iPads this Mac knows:"
  for i in "${ipads[@]}"; do
    printf '  %s  %s (%s, iPadOS %s, %s)\n' "$(field "$i" hardwareProperties.udid)" \
      "$(field "$i" deviceProperties.name)" "$(field "$i" hardwareProperties.marketingName)" \
      "$(field "$i" deviceProperties.osVersionNumber)" "$(field "$i" connectionProperties.pairingState)"
  done
  if (( ${#ipads[@]} > 1 )); then
    info "Run again with the UDID of the iPad to use: scripts/install-ipad.sh <UDID>"
    exit 1
  fi
  udid="$(field "${ipads[0]}" hardwareProperties.udid)"
fi

index=""
for ((i = 0; i < count; i++)); do
  if [[ "$(field "$i" hardwareProperties.udid)" == "$udid" ]]; then index="$i"; break; fi
done
[[ -n "$index" ]] || fail "no device with UDID $udid. Run without a UDID to list your iPads."
[[ "$(field "$index" hardwareProperties.deviceType)" == "iPad" ]] || fail "$udid is not an iPad. Panda Stream runs on iPad only."
name="$(field "$index" deviceProperties.name)"
os="$(field "$index" deviceProperties.osVersionNumber)"
[[ -z "$os" || "${os%%.*}" -ge 17 ]] || fail "$name runs iPadOS $os. Panda Stream needs iPadOS 17 or later."
if [[ "$(field "$index" deviceProperties.developerModeStatus)" == "disabled" ]]; then
  info "Developer Mode is off on $name."
  first_run_help
  exit 1
fi
info "Using $name ($udid)."

# 2. Build ------------------------------------------------------------------------------
info "Building Panda Stream for iPad (this takes a few minutes the first time)..."
log="$DD/build-ipad.log"
if ! xcodebuild -workspace "$ROOT/StudioDesk.xcworkspace" -scheme StudioDesk \
      -configuration Release -destination "platform=iOS,id=$udid" \
      -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
      build >"$log" 2>&1; then
  grep -E 'error:|requires a development team|No Account|No profiles|Developer Mode' "$log" | sort -u | head -n 15 >&2 || true
  tail -n 5 "$log" >&2
  fail "the build failed (see above). Check your Team ID in Config/Signing.local.xcconfig and that your Apple ID is signed in under Xcode > Settings > Accounts."
fi
BUILT="$(find "$PRODUCTS/Release-iphoneos" -maxdepth 1 -name '*.app' -print -quit 2>/dev/null || true)"
[[ -n "$BUILT" && -d "$BUILT" ]] || fail "build finished but no .app was found in $PRODUCTS/Release-iphoneos."
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$BUILT/Info.plist")"

# 3. Install and launch -----------------------------------------------------------------
info "Installing $bundle_id on $name..."
if ! xcrun devicectl device install app --device "$udid" "$BUILT"; then
  first_run_help
  fail "install failed. Make sure the iPad is unlocked and still connected."
fi

info "Opening Panda Stream..."
if ! xcrun devicectl device process launch --device "$udid" "$bundle_id" >/dev/null 2>&1; then
  info "Installed, but the app could not be opened from here (the iPad may be locked, or the"
  info "developer is not trusted yet)."
  first_run_help
  exit 0
fi
info ""
info "Panda Stream is installed and open on $name."
info "With a free Personal Team the app stops opening after 7 days; run this script again to refresh it."
