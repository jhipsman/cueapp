#!/bin/bash
# Archives a Cue Apple app, signs it with Apple's cloud-managed
# distribution certificate and uploads it to TestFlight. No Mac, keychain,
# .p12 or provisioning profile is needed: Xcode creates and keeps those in
# Johnny's Apple account, using the App Store Connect API key.
#
#   tools/apple/testflight.sh <project> <scheme> <sdk>
#   e.g. tools/apple/testflight.sh appletv/CueTV.xcodeproj CueTV appletvos
#
# Needs: APPLE_TEAM_ID, ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (the
# text of the AuthKey_XXXX.p8 file). Team key with the Admin role, which
# cloud-managed signing requires.
# Optional: CUE_BUNDLE_ID (default me.cuetv.app, the one App Store Connect
# record that holds both the Apple TV and iPhone apps), CUE_BUILD_NUMBER.
set -euo pipefail

project=${1:?project}
scheme=${2:?scheme}
sdk=${3:?sdk, e.g. appletvos or iphoneos}

missing=()
for name in APPLE_TEAM_ID ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8; do
  [ -n "${!name:-}" ] || missing+=("$name")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "::error::Missing repository secrets: ${missing[*]}. See docs/testflight.md."
  exit 1
fi

bundle_id=${CUE_BUNDLE_ID:-me.cuetv.app}
root=$(cd "$(dirname "$0")/../.." && pwd)
marketing=$(tr -d '[:space:]' < "$root/VERSION")
# Always increasing, and the same scheme for every platform on the record.
build=${CUE_BUILD_NUMBER:-$(date -u +%y%m%d).$(date -u +%H%M)}

work=${RUNNER_TEMP:-$(mktemp -d)}/testflight-$scheme
rm -rf "$work"
mkdir -p "$work"
key="$work/AuthKey_$ASC_KEY_ID.p8"
trap 'rm -f "$key"' EXIT
umask 077
printf '%s\n' "$ASC_KEY_P8" > "$key"
umask 022
auth=(-allowProvisioningUpdates
      -authenticationKeyPath "$key"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")

xcodebuild -version
echo "Building $scheme $marketing ($build) as $bundle_id for $sdk"

# Archive unsigned: signing here would make Xcode create a new development
# certificate on every run. The export below does the real signing.
xcodebuild archive \
  -project "$root/$project" -scheme "$scheme" -configuration Release -sdk "$sdk" \
  -destination "generic/platform=$( [ "$sdk" = appletvos ] && echo tvOS || echo iOS )" \
  -archivePath "$work/Cue.xcarchive" -derivedDataPath "$work/derived" \
  PRODUCT_BUNDLE_IDENTIFIER="$bundle_id" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  MARKETING_VERSION="$marketing" CURRENT_PROJECT_VERSION="$build" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  > "$work/archive.log" 2>&1 || {
    grep -E "error:|\*\* ARCHIVE FAILED" "$work/archive.log" | head -40
    tail -30 "$work/archive.log"
    exit 1
  }

app=$(find "$work/Cue.xcarchive/Products/Applications" -maxdepth 1 -name '*.app' | head -1)
# Cue only uses standard HTTPS, which is exempt from export rules. Saying so
# here skips TestFlight's "Missing Compliance" question on every build. The
# export below signs the app after this change.
/usr/libexec/PlistBuddy -c "Delete :ITSAppUsesNonExemptEncryption" "$app/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :ITSAppUsesNonExemptEncryption bool false" "$app/Info.plist"
python3 - "$app" "$bundle_id" <<'PY'
import pathlib, plistlib, sys
app, want = pathlib.Path(sys.argv[1]), sys.argv[2]
info = plistlib.loads((app / "Info.plist").read_bytes())
if info["CFBundleIdentifier"] != want:
    sys.exit(f"::error::Archived {info['CFBundleIdentifier']}, expected {want}")
# Debug-only test viewer settings and fixtures stay out of TestFlight.
if info.get("CueTraceHost") or info.get("CueTraceKey") or any(app.rglob("clock.mp4")):
    sys.exit("::error::The release app contains a test fixture or viewer configuration")
print(f"::notice::{info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})")
PY

# Internal testing only: the full Cue is a personal build, not one for
# external testers or App Review.
cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><true/>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive \
  -archivePath "$work/Cue.xcarchive" -exportPath "$work/export" \
  -exportOptionsPlist "$work/ExportOptions.plist" "${auth[@]}" \
  > "$work/export.log" 2>&1 || {
    grep -iE "error|fail|no account|app record|bundle" "$work/export.log" | head -40
    tail -30 "$work/export.log"
    exit 1
  }
tail -5 "$work/export.log"
echo "::notice::Uploaded $scheme $marketing ($build). TestFlight shows it after Apple finishes processing, usually 5 to 30 minutes."
