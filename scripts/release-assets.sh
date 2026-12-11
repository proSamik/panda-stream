#!/usr/bin/env bash
#
# Builds the downloadable files for the current version and attaches them to the matching
# GitHub release (v<version>). Maintainers only: it needs the project's own certificates.
#
#   Panda-Stream-Sender-<version>.dmg       Mac app, Developer ID signed, notarized and stapled
#   Panda-Stream-<version>-sideload.ipa     iPad app, unsigned, for Sideloadly or AltStore to re-sign
#   Panda-Stream-<version>-SHA256SUMS.txt   SHA-256 checksums of the files above
#   TestFlight                              iPad build uploaded to App Store Connect for the public beta
#
# Usage: scripts/release-assets.sh [--skip-mac] [--skip-ipa] [--skip-testflight] [--no-submit] [--no-upload] [--keep]
#   --skip-*           leave out one part
#   --no-submit        upload to TestFlight and set up the group, but don't submit for beta review
#   --no-upload        build only; do not touch the GitHub release
#   --keep             keep the build folder (archives, logs) instead of deleting it
#
# Version and build numbers live in the Xcode projects: MARKETING_VERSION (the same for both apps)
# and CURRENT_PROJECT_VERSION, a plain counter per app (1, 2, 3 ...). Each build uses the counter as
# it is. After a successful App Store Connect upload the script raises that app's counter by one,
# because Apple never takes the same build number twice for a version; commit that change. When
# you raise MARKETING_VERSION you may set both counters back to 1.
#
# Needs, on the release Mac:
#   - Config/Signing.local.xcconfig with DEVELOPMENT_TEAM (scripts/setup.sh)
#   - "Developer ID Application" and "Apple Distribution" certificates in the keychain
#   - an App Store Connect API key: ASC_KEY_ID and ASC_ISSUER_ID in the environment or in
#     ~/.appstoreconnect/panda-stream.env, and the key at ~/.appstoreconnect/private_keys/AuthKey_<id>.p8
#   - gh, signed in with write access to the repository
# Optional: TESTFLIGHT_GROUP (default "Public Beta"), TESTFLIGHT_FEEDBACK_EMAIL (needed once, for
# the first beta review), DERIVED_DATA (build folder).
#
# Public builds never contain your Config/Secrets.local.xcconfig values: they are blanked below.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="proSamik/panda-stream"
BUNDLE_ID="com.prosamik.pandastream"
MAC_APP="Panda Stream Sender"

fail() { printf 'Error: %s\n' "$1" >&2; exit 1; }
info() { printf '\n==> %s\n' "$1"; }
note() { printf '    %s\n' "$1"; }

do_mac=true; do_ipa=true; do_tf=true; upload=true; keep=false; submit=true
for arg in "$@"; do
  case "$arg" in
    --skip-mac) do_mac=false ;;
    --skip-ipa) do_ipa=false ;;
    --skip-testflight) do_tf=false ;;
    --no-upload) upload=false ;;
    --no-submit) submit=false ;;
    --keep) keep=true ;;
    -h|--help) sed -n '3,33p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option: $arg (try --help)" ;;
  esac
done

# 0. Settings -----------------------------------------------------------------------------
SIGNING="$ROOT/Config/Signing.local.xcconfig"
[[ -f "$SIGNING" ]] || fail "no Config/Signing.local.xcconfig. Run scripts/setup.sh first."
TEAM="$(sed -nE 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*([A-Z0-9]{10}).*/\1/p' "$SIGNING" | tail -n 1)"
[[ -n "$TEAM" ]] || fail "Config/Signing.local.xcconfig has no DEVELOPMENT_TEAM."

version_of() {
  sed -nE 's/^[[:space:]]*MARKETING_VERSION = ([0-9.]+);/\1/p' "$1" | sort -u
}
VERSION="$(version_of "$ROOT/Apps/StudioDesk/StudioDesk.xcodeproj/project.pbxproj")"
MAC_VERSION="$(version_of "$ROOT/Apps/StudioSender/StudioSender.xcodeproj/project.pbxproj")"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "could not read one MARKETING_VERSION from the iPad project (got '$VERSION')."
[[ "$VERSION" == "$MAC_VERSION" ]] || fail "the iPad app is $VERSION but the Mac app is $MAC_VERSION. Make them match first."
TAG="v$VERSION"
IPAD_PROJECT="$ROOT/Apps/StudioDesk/StudioDesk.xcodeproj/project.pbxproj"
build_of() { sed -nE 's/^[[:space:]]*CURRENT_PROJECT_VERSION = ([0-9]+);/\1/p' "$1" | sort -u; }
BUILD_NUMBER="$(build_of "$IPAD_PROJECT")"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || fail "could not read one CURRENT_PROJECT_VERSION from the iPad project (got '$BUILD_NUMBER')."
bump_build() { # bump_build <project.pbxproj>: raises the build counter by one after an upload
  local next=$(( $(build_of "$1") + 1 ))
  sed -i '' -E "s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = $next;/" "$1"
  note "Raised the build number in ${1#"$ROOT"/} to $next for the next upload. Commit it."
}

if [[ -f "$HOME/.appstoreconnect/panda-stream.env" ]]; then
  # shellcheck disable=SC1091
  source "$HOME/.appstoreconnect/panda-stream.env"
fi
ASC_KEY_ID="${ASC_KEY_ID:-}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-}"
ASC_KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
if [[ "$do_mac" == true || "$do_tf" == true ]]; then
  [[ -n "$ASC_KEY_ID" && -n "$ASC_ISSUER_ID" ]] || fail "set ASC_KEY_ID and ASC_ISSUER_ID (or put them in ~/.appstoreconnect/panda-stream.env)."
  [[ -f "$ASC_KEY" ]] || fail "App Store Connect key not found at $ASC_KEY."
fi
if [[ "$upload" == true ]]; then
  gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1 \
    || fail "GitHub release $TAG does not exist yet. Create it first (gh release create $TAG), or use --no-upload."
fi

# Blank every personal default from Config/Secrets.local.xcconfig, and pin the official bundle IDs.
PUBLIC=(BUNDLE_ID_PREFIX=com.prosamik
  STUDIODESK_YOUTUBE_API_KEY= STUDIODESK_YOUTUBE_HANDLE= STUDIODESK_TWITCH_CHANNEL=
  STUDIODESK_YOUTUBE_STREAM_KEY= STUDIODESK_GOOGLE_CLIENT_ID=)

if [[ -n "${DERIVED_DATA:-}" ]]; then WORK="$DERIVED_DATA"; else WORK="$(mktemp -d "${TMPDIR:-/tmp}/panda-stream-release.XXXXXX")"; fi
OUT="$ROOT/build/release/$VERSION"
mkdir -p "$WORK" "$OUT"
cleanup() { if [[ "$keep" == false ]]; then rm -rf "$WORK"; fi; }
trap cleanup EXIT
info "Panda Stream $VERSION (build $BUILD_NUMBER). Files go to build/release/$VERSION."

xcb() { # xcb <log name> <xcodebuild args...>: quiet build, shows the errors if it fails
  local log="$WORK/$1.log"; shift
  if ! xcodebuild "$@" >"$log" 2>&1; then
    grep -E 'error:|warning: .*sign' "$log" | sort -u | head -n 20 >&2 || true
    tail -n 5 "$log" >&2
    fail "xcodebuild failed (full log: $log, kept with --keep)."
  fi
}

# Untouched by every public build: the personal secrets must not appear in any shipped file.
assert_no_secrets() { # assert_no_secrets <path>
  local secrets="$ROOT/Config/Secrets.local.xcconfig" value
  [[ -f "$secrets" ]] || return 0
  while IFS= read -r value; do
    [[ ${#value} -ge 6 ]] || continue
    if grep -rqF -- "$value" "$1"; then fail "a value from Config/Secrets.local.xcconfig ended up in $1."; fi
  done < <(sed -nE 's/^[[:space:]]*STUDIODESK_[A-Z_]+[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\1/p' "$secrets")
}

# App Store Connect API (JWT signed with openssl, no extra tools) ---------------------------
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
asc_token() {
  local now header payload der r s
  now="$(date +%s)"
  header="$(printf '{"alg":"ES256","kid":"%s","typ":"JWT"}' "$ASC_KEY_ID" | b64url)"
  payload="$(printf '{"iss":"%s","iat":%d,"exp":%d,"aud":"appstoreconnect-v1"}' "$ASC_ISSUER_ID" "$now" $((now + 900)) | b64url)"
  # openssl signs in DER; JWT wants the two 32-byte integers r and s back to back.
  der="$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$ASC_KEY" | openssl asn1parse -inform DER \
    | awk -F: '/INTEGER/ {print $NF}')"
  r="$(sed -n 1p <<<"$der")"; s="$(sed -n 2p <<<"$der")"
  pad() { local v="$1"; while ((${#v} > 64)); do v="${v#00}"; done; while ((${#v} < 64)); do v="0$v"; done; printf '%s' "$v"; }
  printf '%s.%s.%s' "$header" "$payload" "$(printf '%s%s' "$(pad "$r")" "$(pad "$s")" | xxd -r -p | b64url)"
}
asc() { # asc METHOD PATH [JSON]: prints the body; fails on HTTP errors
  local method="$1" path="$2" body="${3:-}" resp code
  resp="$WORK/asc-response.json"
  code="$(curl -sS -o "$resp" -w '%{http_code}' -X "$method" "https://api.appstoreconnect.apple.com$path" \
    -H "Authorization: Bearer $(asc_token)" -H 'Content-Type: application/json' ${body:+--data "$body"})"
  if [[ "$code" != 2* ]]; then
    printf 'App Store Connect %s %s answered %s:\n' "$method" "$path" "$code" >&2
    plutil -extract errors json -o - "$resp" 2>/dev/null >&2 || cat "$resp" >&2
    return 1
  fi
  cat "$resp"
}
json() { plutil -extract "$1" raw -o - - 2>/dev/null || true; } # json <key path> < file

# 1. Mac: Developer ID DMG -----------------------------------------------------------------
build_mac() {
  info "Mac: archiving $MAC_APP with Developer ID"
  local archive="$WORK/StudioSender.xcarchive" app dmg stage
  # An -xcconfig file outranks Config/Signing.xcconfig, including its [sdk=macosx*] identity.
  printf 'CODE_SIGN_STYLE = Manual\nCODE_SIGN_IDENTITY = Developer ID Application\nCODE_SIGN_IDENTITY[sdk=macosx*] = Developer ID Application\nPROVISIONING_PROFILE_SPECIFIER =\nOTHER_CODE_SIGN_FLAGS = --timestamp\n' >"$WORK/DeveloperID.xcconfig"
  xcb mac-archive -xcconfig "$WORK/DeveloperID.xcconfig" -workspace "$ROOT/StudioDesk.xcworkspace" -scheme StudioSender -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$archive" -derivedDataPath "$WORK/dd-mac" \
    "${PUBLIC[@]}" DEVELOPMENT_TEAM="$TEAM" archive
  app="$archive/Products/Applications/$MAC_APP.app"
  [[ -d "$app" ]] || fail "the archive has no $MAC_APP.app."
  codesign --verify --deep --strict "$app" || fail "the Mac app's signature is not valid."
  local sig ents
  sig="$(codesign -dvv "$app" 2>&1)"; ents="$(codesign -d --entitlements - "$app" 2>/dev/null)"
  [[ "$sig" == *"Authority=Developer ID Application"* ]] || fail "the Mac app is not signed with Developer ID."
  [[ "$sig" == *"(runtime)"* ]] || fail "the Mac app does not use the hardened runtime."
  [[ "$ents" != *get-task-allow* ]] || fail "the Mac app still allows debugging (get-task-allow)."
  assert_no_secrets "$app"

  info "Mac: making the disk image"
  dmg="$OUT/Panda-Stream-Sender-$VERSION.dmg"
  stage="$WORK/dmg"
  rm -rf "$stage" "$dmg"; mkdir -p "$stage"
  ditto "$app" "$stage/$MAC_APP.app"
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname "$MAC_APP $VERSION" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
  codesign --sign "Developer ID Application" --timestamp "$dmg"

  info "Mac: notarizing (usually a few minutes)"
  local result="$WORK/notary.json" status id
  xcrun notarytool submit "$dmg" --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
    --wait --output-format json >"$result" || true
  status="$(json status <"$result")"; id="$(json id <"$result")"
  if [[ "$status" != "Accepted" ]]; then
    [[ -n "$id" ]] && xcrun notarytool log "$id" --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" >&2 || cat "$result" >&2
    fail "notarization ended with status '${status:-unknown}'."
  fi
  xcrun stapler staple -q "$dmg"
  xcrun stapler validate -q "$dmg" || fail "the notarization ticket is not stapled to the DMG."
  spctl -a -vv -t open --context context:primary-signature "$dmg" 2>&1 | sed -E 's/ \([A-Z0-9]{10}\)$//; s/^/    /'
  spctl -a -t open --context context:primary-signature "$dmg" 2>/dev/null || fail "Gatekeeper rejects the DMG."
  BUILT+=("$dmg"); note "OK: $(basename "$dmg")"
}

# 2. iPad: unsigned IPA for sideloading ----------------------------------------------------
build_ipa() {
  info "iPad: building the sideload IPA (unsigned; the sideloading tool signs it)"
  local archive="$WORK/StudioDesk-sideload.xcarchive" app ipa payload
  xcb ipa-archive -workspace "$ROOT/StudioDesk.xcworkspace" -scheme StudioDesk -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$archive" -derivedDataPath "$WORK/dd-ios" \
    "${PUBLIC[@]}" DEVELOPMENT_TEAM= CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= archive
  app="$(find "$archive/Products/Applications" -maxdepth 1 -name '*.app' -print -quit)"
  [[ -n "$app" ]] || fail "the archive has no iPad app."
  payload="$WORK/ipa/Payload"
  rm -rf "$WORK/ipa"; mkdir -p "$payload"
  ditto "$app" "$payload/$(basename "$app")"
  rm -rf "$payload"/*.app/_CodeSignature "$payload"/*.app/embedded.mobileprovision
  if grep -rqF -- "$TEAM" "$payload"; then fail "the team ID ended up inside the sideload IPA."; fi
  assert_no_secrets "$payload"
  ipa="$OUT/Panda-Stream-$VERSION-sideload.ipa"
  rm -f "$ipa"
  (cd "$WORK/ipa" && /usr/bin/zip -qry -X "$ipa" Payload)
  BUILT+=("$ipa"); note "OK: $(basename "$ipa")"
}

# 3. TestFlight ----------------------------------------------------------------------------
testflight_profile() { # Installs an App Store profile for the iPad app and prints its name
  local name="Panda Stream App Store" bundle cert profiles pid dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  # The identifier filter also matches longer IDs (…pandastream.sender), so pick the exact one.
  bundle="$(asc GET "/v1/bundleIds?filter%5Bidentifier%5D=$BUNDLE_ID&limit=50" | python3 -c 'import json,sys
d=[b for b in json.load(sys.stdin)["data"] if b["attributes"]["identifier"]==sys.argv[1]]; print(d[0]["id"] if d else "")' "$BUNDLE_ID")"
  [[ -n "$bundle" ]] || fail "bundle ID $BUNDLE_ID is not registered for this team."
  profiles="$(asc GET "/v1/bundleIds/$bundle/profiles?limit=50")"
  pid="$(python3 -c 'import json,sys
d=json.load(sys.stdin)["data"]
ok=[p for p in d if p["attributes"]["profileType"]=="IOS_APP_STORE" and p["attributes"]["profileState"]=="ACTIVE" and p["attributes"]["name"]==sys.argv[1]]
print(ok[0]["id"] if ok else "")' "$name" <<<"$profiles")"
  if [[ -z "$pid" ]]; then
    cert="$(asc GET '/v1/certificates?filter%5BcertificateType%5D=DISTRIBUTION&limit=50' | python3 -c 'import json,sys
d=[c for c in json.load(sys.stdin)["data"] if c["attributes"].get("expirationDate","")>""]
d.sort(key=lambda c:c["attributes"]["expirationDate"]); print(d[-1]["id"] if d else "")')"
    [[ -n "$cert" ]] || fail "no Apple Distribution certificate found in App Store Connect."
    pid="$(asc POST /v1/profiles "$(printf '{"data":{"type":"profiles","attributes":{"name":"%s","profileType":"IOS_APP_STORE"},"relationships":{"bundleId":{"data":{"type":"bundleIds","id":"%s"}},"certificates":{"data":[{"type":"certificates","id":"%s"}]}}}}' "$name" "$bundle" "$cert")" | json data.id)"
  fi
  mkdir -p "$dir"
  asc GET "/v1/profiles/$pid" | json data.attributes.profileContent | base64 -D >"$dir/panda-stream-app-store.mobileprovision"
  printf '%s' "$name"
}

build_testflight() {
  info "TestFlight: checking the App Store Connect app record"
  local app_id archive="$WORK/StudioDesk-appstore.xcarchive" export="$WORK/export" profile ipa
  app_id="$(asc GET "/v1/apps?filter%5BbundleId%5D=$BUNDLE_ID" | python3 -c 'import json,sys
d=[a for a in json.load(sys.stdin)["data"] if a["attributes"]["bundleId"]==sys.argv[1]]; print(d[0]["id"] if d else "")' "$BUNDLE_ID")"
  if [[ -z "$app_id" ]]; then
    note "No App Store Connect app for $BUNDLE_ID yet. Create it once (App Store Connect > Apps > + > New App,"
    note "platform iOS, bundle ID $BUNDLE_ID), then run this script again. Skipping TestFlight."
    TF_SKIPPED=true; return 0
  fi
  profile="$(testflight_profile)"

  info "TestFlight: archiving with Apple Distribution (build $BUILD_NUMBER)"
  xcb tf-archive -workspace "$ROOT/StudioDesk.xcworkspace" -scheme StudioDesk -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$archive" -derivedDataPath "$WORK/dd-ios" \
    "${PUBLIC[@]}" DEVELOPMENT_TEAM="$TEAM" -allowProvisioningUpdates archive
  cat >"$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict><key>$BUNDLE_ID</key><string>$profile</string></dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
  xcb tf-export -exportArchive -archivePath "$archive" -exportPath "$export" -exportOptionsPlist "$WORK/ExportOptions.plist"
  ipa="$(find "$export" -maxdepth 1 -name '*.ipa' -print -quit)"
  [[ -n "$ipa" ]] || fail "the export made no IPA."
  assert_no_secrets "$ipa"

  info "TestFlight: uploading"
  xcrun altool --upload-app --type ios --file "$ipa" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" >"$WORK/altool.log" 2>&1 \
    || { tail -n 20 "$WORK/altool.log" >&2; fail "the upload failed."; }
  bump_build "$IPAD_PROJECT"

  info "TestFlight: waiting for Apple to process the build (often 5 to 20 minutes)"
  local build="" state="" i
  for ((i = 0; i < 90; i++)); do
    read -r build state < <(asc GET "/v1/builds?filter%5Bapp%5D=$app_id&filter%5Bversion%5D=$BUILD_NUMBER&filter%5BpreReleaseVersion.version%5D=$VERSION&limit=1" \
      | python3 -c 'import json,sys
d=json.load(sys.stdin)["data"]; print((d[0]["id"]+" "+d[0]["attributes"]["processingState"]) if d else "- -")')
    [[ "$state" == "VALID" ]] && break
    [[ "$state" == "INVALID" || "$state" == "FAILED" ]] && fail "App Store Connect rejected build $BUILD_NUMBER ($state)."
    sleep 20
  done
  [[ "$state" == "VALID" ]] || fail "build $BUILD_NUMBER is still processing. Run again later with --skip-mac --skip-ipa."
  # Standard encryption only (also declared in Info.plist with ITSAppUsesNonExemptEncryption = NO).
  asc PATCH "/v1/builds/$build" "{\"data\":{\"type\":\"builds\",\"id\":\"$build\",\"attributes\":{\"usesNonExemptEncryption\":false}}}" >/dev/null 2>&1 || true

  info "TestFlight: public beta group"
  local group_name="${TESTFLIGHT_GROUP:-Public Beta}" group link
  group="$(asc GET "/v1/apps/$app_id/betaGroups?limit=50" | python3 -c 'import json,sys
d=[g for g in json.load(sys.stdin)["data"] if g["attributes"]["name"]==sys.argv[1]]; print(d[0]["id"] if d else "")' "$group_name")"
  if [[ -z "$group" ]]; then
    group="$(asc POST /v1/betaGroups "{\"data\":{\"type\":\"betaGroups\",\"attributes\":{\"name\":\"$group_name\",\"publicLinkEnabled\":true,\"publicLinkLimitEnabled\":false,\"feedbackEnabled\":true},\"relationships\":{\"app\":{\"data\":{\"type\":\"apps\",\"id\":\"$app_id\"}}}}}" | json data.id)"
  fi

  # What to test, then the beta app description and feedback email (needed before the first review).
  asc POST /v1/betaBuildLocalizations "{\"data\":{\"type\":\"betaBuildLocalizations\",\"attributes\":{\"locale\":\"en-US\",\"whatsNew\":\"Panda Stream $VERSION. See https://github.com/$REPO/releases/tag/$TAG\"},\"relationships\":{\"build\":{\"data\":{\"type\":\"builds\",\"id\":\"$build\"}}}}}" >/dev/null 2>&1 || true
  local loc
  loc="$(asc GET "/v1/apps/$app_id/betaAppLocalizations" | json data.0.id)"
  local desc="Panda Stream turns an iPad into a live-streaming studio. Pair it with the free Panda Stream Sender app on a Mac (https://github.com/$REPO/releases/latest): the Mac sends its screen, camera and audio over an encrypted link, and the iPad mixes scenes and streams to Twitch, YouTube or any RTMPS server. Open source under the GNU AGPL-3.0."
  local email="${TESTFLIGHT_FEEDBACK_EMAIL:-}"
  local attrs="\"description\":\"$desc\"${email:+,\"feedbackEmail\":\"$email\"}"
  if [[ -z "$loc" ]]; then
    asc POST /v1/betaAppLocalizations "{\"data\":{\"type\":\"betaAppLocalizations\",\"attributes\":{\"locale\":\"en-US\",$attrs},\"relationships\":{\"app\":{\"data\":{\"type\":\"apps\",\"id\":\"$app_id\"}}}}}" >/dev/null
  else
    asc PATCH "/v1/betaAppLocalizations/$loc" "{\"data\":{\"type\":\"betaAppLocalizations\",\"id\":\"$loc\",\"attributes\":{$attrs}}}" >/dev/null
  fi

  # Apple answers 404 for a fresh build until the test information exists, so try a few times.
  local added=false
  for ((i = 0; i < 10; i++)); do
    if asc POST "/v1/betaGroups/$group/relationships/builds" "{\"data\":[{\"type\":\"builds\",\"id\":\"$build\"}]}" >/dev/null 2>&1; then
      added=true; break
    fi
    sleep 30
  done
  [[ "$added" == true ]] || fail "could not add build $BUILD_NUMBER to the group \"$group_name\". Add it in App Store Connect > TestFlight."

  if [[ "$submit" == false ]]; then
    note "Not submitted for beta review (--no-submit). Submit it in App Store Connect > TestFlight when ready."
  else
  info "TestFlight: submitting build $BUILD_NUMBER for beta review"
  if asc POST /v1/betaAppReviewSubmissions "{\"data\":{\"type\":\"betaAppReviewSubmissions\",\"relationships\":{\"build\":{\"data\":{\"type\":\"builds\",\"id\":\"$build\"}}}}}" >/dev/null; then
    note "Submitted. Beta review usually takes a day; testers can join once it is approved."
  else
    note "Not submitted (see above). Usually the beta feedback email or review contact is missing:"
    note "App Store Connect > Panda Stream > TestFlight > Test Information. Then submit the build from the group."
  fi
  fi
  link="$(asc GET "/v1/betaGroups/$group" | json data.attributes.publicLink)"
  if [[ -n "$link" ]]; then
    TF_LINK="$link"; note "Public TestFlight link: $link"
  else
    note "The public link appears once the first build passes beta review."
  fi
}

# 4. Run -----------------------------------------------------------------------------------
TF_SKIPPED=false; TF_LINK=""; BUILT=()
[[ "$do_mac" == true ]] && build_mac
[[ "$do_ipa" == true ]] && build_ipa
[[ "$do_tf" == true ]] && build_testflight

if [[ "$do_mac" == true && "$do_ipa" == true ]]; then
  info "Checksums"
  SUMS="$OUT/Panda-Stream-$VERSION-SHA256SUMS.txt"
  (cd "$OUT" && for f in "${BUILT[@]}"; do shasum -a 256 "$(basename "$f")"; done >"$SUMS")
  sed 's/^/    /' "$SUMS"
  BUILT+=("$SUMS")
elif ((${#BUILT[@]} > 0)); then
  note "Only part of the files were built, so the checksums file is left as it is. Build everything to refresh it."
fi

if [[ "$upload" == true ]]; then
  info "Updating the GitHub release $TAG"
  if ((${#BUILT[@]} > 0)); then gh release upload "$TAG" "${BUILT[@]}" --repo "$REPO" --clobber; fi
  if [[ -n "$TF_LINK" ]]; then
    body="$(gh release view "$TAG" --repo "$REPO" --json body --jq .body)"
    if [[ "$body" != *"$TF_LINK"* ]]; then
      printf '%s\n\n**iPad beta on TestFlight:** %s\n' "$body" "$TF_LINK" | gh release edit "$TAG" --repo "$REPO" --notes-file -
    fi
  fi
  note "https://github.com/$REPO/releases/tag/$TAG"
fi
[[ "$TF_SKIPPED" == true ]] && note "Reminder: TestFlight was skipped because the App Store Connect app does not exist yet."
info "Done."
