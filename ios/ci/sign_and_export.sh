#!/usr/bin/env bash
# Signs the unsigned Flutter archive (build/ios/archive/Runner.xcarchive) and
# exports an .ipa into build/ios/ipa/.
#
# Usage: ios/ci/sign_and_export.sh <ad-hoc|app-store>
# Env:   P12     Apple Distribution certificate (.p12), base64
#        P12_PW  password of the .p12
#        PROFILE provisioning profile (.mobileprovision), base64
#                ad-hoc: an Ad Hoc profile listing the testers' device UDIDs
#                app-store: an App Store profile
# The ExportOptions.plist is generated from the profile, so nothing about the
# team or profile name is hard-coded in the repository.
set -euo pipefail

METHOD="${1:?usage: sign_and_export.sh <ad-hoc|app-store>}"
BUNDLE_ID="com.allelejeans.collect"
ARCHIVE="build/ios/archive/Runner.xcarchive"
TMP="${RUNNER_TEMP:-$(mktemp -d)}"

[ -d "$ARCHIVE" ] || { echo "missing $ARCHIVE (run flutter build ipa --no-codesign first)"; exit 1; }

# Temporary keychain holding only the distribution certificate.
KC="$TMP/ci.keychain-db"
KC_PW="$(uuidgen)"
echo "$P12" | base64 --decode > "$TMP/cert.p12"
security create-keychain -p "$KC_PW" "$KC"
security set-keychain-settings -lut 3600 "$KC"
security unlock-keychain -p "$KC_PW" "$KC"
security import "$TMP/cert.p12" -P "$P12_PW" -A -t cert -f pkcs12 -k "$KC"
security set-key-partition-list -S apple-tool:,apple: -k "$KC_PW" "$KC" > /dev/null
# Keep the login keychain in the search list as well.
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')

# Install the provisioning profile and read its identity.
PP="$TMP/app.mobileprovision"
echo "$PROFILE" | base64 --decode > "$PP"
security cms -D -i "$PP" > "$TMP/profile.plist"
UUID=$(/usr/libexec/PlistBuddy -c 'Print UUID' "$TMP/profile.plist")
NAME=$(/usr/libexec/PlistBuddy -c 'Print Name' "$TMP/profile.plist")
TEAM=$(/usr/libexec/PlistBuddy -c 'Print TeamIdentifier:0' "$TMP/profile.plist")
for d in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
  mkdir -p "$d"
  cp "$PP" "$d/$UUID.mobileprovision"
done
echo "Profile: $NAME ($UUID), team $TEAM, method $METHOD"

cat > "$TMP/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>$METHOD</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key>
  <dict><key>$BUNDLE_ID</key><string>$NAME</string></dict>
  <key>stripSwiftSymbols</key><true/>
</dict>
</plist>
EOF

rm -rf build/ios/ipa
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$TMP/ExportOptions.plist" \
  -exportPath build/ios/ipa
ls -la build/ios/ipa
