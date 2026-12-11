#!/usr/bin/env bash
#
# One-time setup for building Panda Stream and Panda Stream Sender from source.
#
# Creates Config/Signing.local.xcconfig (your Apple Team ID and bundle ID prefix) and
# Config/Secrets.local.xcconfig (optional stream defaults). Both files are git-ignored.
#
# Usage: scripts/setup.sh [--force]
#   --force   replace an existing Config/Signing.local.xcconfig without asking
#
# Non-interactive use: set PANDA_TEAM_ID and PANDA_BUNDLE_PREFIX in the environment.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$ROOT/Config"
SIGNING="$CONFIG/Signing.local.xcconfig"
SECRETS="$CONFIG/Secrets.local.xcconfig"
MIN_XCODE=26

fail() { printf 'Error: %s\n' "$1" >&2; exit 1; }
info() { printf '%s\n' "$1"; }

force=false
for arg in "$@"; do
  case "$arg" in
    --force) force=true ;;
    -h|--help) sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option: $arg (try --help)" ;;
  esac
done

# 1. Tools ------------------------------------------------------------------------------
[[ "$(uname -s)" == "Darwin" ]] || fail "this needs a Mac."
[[ "$(uname -m)" == "arm64" ]] || info "Warning: Panda Stream Sender needs a Mac with Apple silicon (M1 or later)."

xcode-select -p >/dev/null 2>&1 \
  || fail "Xcode command-line tools are missing. Install Xcode from the App Store, open it once, then run: xcode-select --install"
command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found. Install Xcode $MIN_XCODE or later from the App Store."
xcode_line="$(xcodebuild -version 2>/dev/null | head -n 1 || true)"
[[ "$xcode_line" == Xcode* ]] \
  || fail "xcodebuild is not using the full Xcode app. Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app"
xcode_major="${xcode_line#Xcode }"; xcode_major="${xcode_major%%.*}"
(( xcode_major >= MIN_XCODE )) || fail "found $xcode_line, but Xcode $MIN_XCODE or later is needed."
info "OK: $xcode_line"

# 2. Signing ----------------------------------------------------------------------------
if [[ -f "$SIGNING" && "$force" == false ]]; then
  info "Config/Signing.local.xcconfig already exists:"
  grep -E '^[[:space:]]*(DEVELOPMENT_TEAM|BUNDLE_ID_PREFIX)' "$SIGNING" | sed 's/^/  /' || true
  if [[ -t 0 ]]; then
    read -r -p "Keep it? [Y/n] " keep
    if [[ "$keep" =~ ^[Nn] ]]; then force=true; fi
  fi
fi

if [[ ! -f "$SIGNING" || "$force" == true ]]; then
  # Team IDs (the OU field) of the valid Apple Development certificates in your keychain.
  teams=""
  for hash in $(security find-identity -v -p codesigning 2>/dev/null \
      | sed -nE 's/^ *[0-9]+\) ([0-9A-F]{40}) "Apple Development: .*/\1/p'); do
    ou="$(security find-certificate -a -Z -p -c "Apple Development" 2>/dev/null \
      | awk -v h="$hash" '/^SHA-1 hash:/ {on = ($3 == h)} on && /BEGIN CERT/,/END CERT/ {if (on) print}' \
      | openssl x509 -noout -subject 2>/dev/null | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p' || true)"
    if [[ -n "$ou" && " $teams " != *" $ou "* ]]; then teams="${teams:+$teams }$ou"; fi
  done

  team="${PANDA_TEAM_ID:-}"
  if [[ -z "$team" ]]; then
    info ""
    info "Your Team ID is 10 letters and digits. Find it in Xcode > Settings > Accounts (select your team),"
    info "or at developer.apple.com/account under Membership details. A free Personal Team works too."
    if [[ -n "$teams" ]]; then info "Team IDs found in your keychain: $teams"; fi
    read -r -p "Team ID: " team
  fi
  team="$(printf '%s' "$team" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')"
  [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || fail "'$team' is not a Team ID. It must be exactly 10 letters or digits, like ABCDE12345."

  default_prefix="com.$(id -un | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')"
  prefix="${PANDA_BUNDLE_PREFIX:-}"
  if [[ -z "$prefix" ]]; then
    info ""
    info "Bundle ID prefix: a reverse-domain name that makes your app IDs unique, like com.yourname."
    info "The apps become <prefix>.pandastream (iPad) and <prefix>.pandastream.sender (Mac). Do not use com.prosamik, which belongs to the official apps."
    read -r -p "Bundle ID prefix [$default_prefix]: " prefix
    prefix="${prefix:-$default_prefix}"
  fi
  [[ "$prefix" =~ ^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)+$ ]] \
    || fail "'$prefix' is not a valid prefix. Use letters, digits and hyphens in dot-separated parts, like com.yourname."

  cat > "$SIGNING" <<CONF
//
//  Signing.local.xcconfig
//  Personal signing settings, written by scripts/setup.sh. Git-ignored: never commit.
//

DEVELOPMENT_TEAM = $team
CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development
BUNDLE_ID_PREFIX = $prefix
CONF
  info "Wrote Config/Signing.local.xcconfig (team $team, apps will be $prefix.pandastream and $prefix.pandastream.sender)."
fi

# 3. Optional secrets -------------------------------------------------------------------
if [[ ! -f "$SECRETS" ]]; then
  cp "$CONFIG/Secrets.local.xcconfig.example" "$SECRETS"
  info "Created Config/Secrets.local.xcconfig (all values empty, which is fine)."
else
  info "Config/Secrets.local.xcconfig already exists, left as is."
fi

for f in "$SIGNING" "$SECRETS"; do
  git -C "$ROOT" check-ignore -q "$f" 2>/dev/null \
    || info "Warning: $(basename "$f") is not git-ignored here. Do not commit it."
done

cat <<'NEXT'

Setup done. Next steps:
  1. Mac app:  scripts/install-mac.sh
  2. iPad app: connect the iPad with a cable, unlock it, then run scripts/install-ipad.sh
Optional: add your YouTube or Twitch details to Config/Secrets.local.xcconfig (see the README),
or enter them later in the iPad app's Settings.
NEXT
