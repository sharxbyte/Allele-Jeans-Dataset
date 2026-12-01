#!/bin/bash
# Allele Collect: build the app with Xcode + Flutter and install it on an iPhone.
#
# Run it again any time to renew the app (every 7 days with a free Apple
# developer account) or to install it on another iPhone. Steps it has already
# done are skipped.
#
# Run: double-click this file in Finder (if macOS blocks it: right-click > Open),
# or in Terminal type  bash  and a space, drag this file in, and press Return.

cd "$(dirname "$0")" || exit 1
FLUTTER_HOME="$HOME/allele-flutter"
PBX="ios/Runner.xcodeproj/project.pbxproj"
SAVED="$HOME/.allele-collect-signing"   # remembers identifier + team for new versions
NONINTERACTIVE="${ALLELE_NONINTERACTIVE:-0}" # 1 = automated check (no signing, no install)

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }
note() { printf '    %s\n' "$1"; }
fail() { printf '\n\033[1;31mStopped: %s\033[0m\n\n' "$1"; [ "$NONINTERACTIVE" = 1 ] || read -r -p "Press Return to close." _; exit 1; }
pause() { [ "$NONINTERACTIVE" = 1 ] || read -r -p "    $1" _; }

say "Allele Collect installer for iPhone"
note "This takes 1-2 hours the first time (mostly downloads), a few minutes after that."

# ---------------------------------------------------------------- 1. Xcode
say "1/6 Checking Xcode"
if ! xcodebuild -version >/dev/null 2>&1; then
  if [ -d /Applications/Xcode.app ]; then
    note "Pointing the command-line tools at Xcode (your Mac password may be needed)."
    sudo xcode-select -s /Applications/Xcode.app/Contents/Developer || true
  fi
fi
if ! xcodebuild -version >/dev/null 2>&1; then
  note "Xcode isn't installed yet. Opening its page in the Mac App Store..."
  [ "$NONINTERACTIVE" = 1 ] || open "macappstore://apps.apple.com/app/id497799835"
  fail "Install Xcode from the App Store page that just opened (free; it's a large download). Open it once, accept the licence and include the iOS platform, then run this installer again."
fi
if xcode-select -p 2>/dev/null | grep -q CommandLineTools; then
  note "Pointing the command-line tools at Xcode (your Mac password may be needed)."
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer || fail "Could not select Xcode. Open Xcode once, then run this again."
fi
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
  note "Finishing Xcode's first-time setup (your Mac password may be needed)."
  sudo xcodebuild -license accept && sudo xcodebuild -runFirstLaunch || fail "Xcode setup did not finish. Open Xcode once, accept everything it asks, then run this again."
fi
note "$(xcodebuild -version | head -1) OK"

# -------------------------------------------------------------- 2. Flutter
say "2/6 Flutter app toolkit (from Google, free)"
if command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
  note "Using the Flutter already installed: $FLUTTER"
else
  if [ ! -x "$FLUTTER_HOME/bin/flutter" ]; then
    note "Downloading Flutter into $FLUTTER_HOME (about 1-2 GB, one time)..."
    git clone --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_HOME" || fail "Could not download Flutter. Check the internet connection and run this again."
  fi
  FLUTTER="$FLUTTER_HOME/bin/flutter"
fi
"$FLUTTER" config --no-analytics >/dev/null 2>&1
"$FLUTTER" --version | head -1 || fail "Flutter did not start."

# ------------------------------------------------------------ 3. CocoaPods
say "3/6 CocoaPods (iOS library manager)"
if ! command -v pod >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    brew install cocoapods
  else
    gem install --user-install cocoapods >/dev/null 2>&1 && export PATH="$(ruby -e 'print Gem.user_dir')/bin:$PATH"
  fi
fi
command -v pod >/dev/null 2>&1 || fail "CocoaPods could not be installed automatically. Install Homebrew (copy the one-line command from https://brew.sh into Terminal), then run:  brew install cocoapods  and run this installer again."
note "CocoaPods $(pod --version) OK"

# ------------------------------------------------------- 4. App identifier
say "4/6 Giving your copy of the app its own identifier"
if grep -q 'PRODUCT_BUNDLE_IDENTIFIER = com.allelejeans.collect;' "$PBX"; then
  SAVED_BUNDLE="" SAVED_TEAM=""
  # shellcheck disable=SC1090
  [ -f "$SAVED" ] && . "$SAVED"
  if [ -n "$SAVED_BUNDLE" ]; then
    note "Re-using the identifier and signing team from your earlier install."
    sed -i '' "s/com\.allelejeans\.collect/$SAVED_BUNDLE/g" "$PBX"
    if [ -n "$SAVED_TEAM" ] && ! grep -q 'DEVELOPMENT_TEAM = ' "$PBX"; then
      # Add the team next to every bundle identifier setting (app + tests).
      sed -i '' "s/^\([[:space:]]*\)PRODUCT_BUNDLE_IDENTIFIER = \($SAVED_BUNDLE[^;]*\);/\1DEVELOPMENT_TEAM = $SAVED_TEAM;\
\1PRODUCT_BUNDLE_IDENTIFIER = \2;/" "$PBX"
    fi
  else
    SUFFIX=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')  # 8 hex characters
    sed -i '' "s/com\.allelejeans\.collect/com.allelecollect.u$SUFFIX/g" "$PBX"
  fi
fi
BUNDLE=$(grep -m1 -o 'PRODUCT_BUNDLE_IDENTIFIER = com\.allelecollect\.u[a-z0-9]*;' "$PBX" | sed 's/.*= //; s/;//')
note "App identifier: ${BUNDLE:-com.allelejeans.collect}"

# --------------------------------------------------- 5. Project preparation
say "5/6 Preparing the project"
DEFINES=()
if [ -f allele_upload.json ]; then
  DEFINES=(--dart-define-from-file=allele_upload.json)
  note "Upload settings found: scans will be sent to Allele automatically."
else
  note "allele_upload.json not found: scans can still be sent with 'Share the .zip'."
fi
"$FLUTTER" pub get || fail "Could not fetch the app's packages. Check the internet connection and run this again."

if [ "$NONINTERACTIVE" = 1 ]; then
  say "Automated check: building without signing"
  "$FLUTTER" build ios --release --no-codesign "${DEFINES[@]}" || fail "Build failed."
  say "Automated check passed"
  exit 0
fi

"$FLUTTER" build ios --config-only --release "${DEFINES[@]}" || fail "Could not prepare the Xcode project."

if ! grep -q 'DEVELOPMENT_TEAM = [A-Z0-9]\{10\};' "$PBX"; then
  say "One-time step in Xcode: sign the app with your free Apple developer account"
  note "Xcode will open now. In Xcode:"
  note "  1. Xcode menu > Settings > Accounts > '+' > Apple ID: sign in with your Apple ID"
  note "     (it then shows '(Personal Team)'). Close the Settings window."
  note "  2. In the left sidebar click 'Runner' (blue icon), then the 'Runner' target,"
  note "     then the 'Signing & Capabilities' tab."
  note "  3. Tick 'Automatically manage signing' and choose your '(Personal Team)' as Team."
  note "     Don't change the Bundle Identifier."
  note "  4. Quit Xcode (Xcode menu > Quit Xcode)."
  open ios/Runner.xcworkspace
  pause "Press Return here when you've done that..."
  grep -q 'DEVELOPMENT_TEAM = [A-Z0-9]\{10\};' "$PBX" || fail "No team was selected. Run this again and choose your '(Personal Team)' in step 3."
fi
TEAM=$(grep -m1 -o 'DEVELOPMENT_TEAM = [A-Z0-9]\{10\};' "$PBX" | sed 's/.*= //; s/;//')
printf 'SAVED_BUNDLE=%s\nSAVED_TEAM=%s\n' "$BUNDLE" "$TEAM" > "$SAVED"
note "Signing team $TEAM set (remembered for future versions)."

# ------------------------------------------------------------- 6. Install
say "6/6 Building and installing on the iPhone"
note "Connect the iPhone (cable, or remote connection) and unlock it."
note "First time on that iPhone: Settings > Privacy & Security > Developer Mode > On."
pause "Press Return when the iPhone is connected and unlocked..."
"$FLUTTER" devices
note "If more than one device is listed, choose the iPhone when asked."
note "The first build takes several minutes."
if "$FLUTTER" run --release "${DEFINES[@]}"; then
  say "Done"
else
  fail "Installing failed. If the iPhone says 'Untrusted Developer': Settings > General > VPN & Device Management > your Apple ID > Trust, then run this again."
fi
note "When the app is open on the iPhone you can close this window."
note "Every 7 days: connect the iPhone and run this installer again."
