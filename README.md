# Allele Collect

A Flutter app for collecting a consented body-measurement dataset for Allele Jeans (contact: Administrator@allelejeans.com).

These were programmed using Visual Studio Code, with the assistance of Claude Code.

Each participant:
1. Confirms they are 18 or older and are the person being scanned.
2. Signs the **Training Data Consent**, and optionally the **Dataset Licence and Trust Agreement** (`assets/legal/`).
3. Enters contact details.
4. Takes a front photo, a side photo and a ~22-second turning video, with the phone on a tripod and spoken guidance.
5. Gets the photos back with numbered yellow guide lines at each tape site, and fills in the tape table: body height, plus for each site the tape height, a relaxed reading and a snug reading.
6. Exports a folder and a `.zip`, and shares it with Allele.

This build has **no sign-in and no encryption**: exports are plain files meant to be sent to Allele.

> **Not open source.** This is a test distribution for gathering training data only. All rights reserved (see [LICENSE](LICENSE)); building or distributing it requires written authorisation from Allele Jeans Company.

## Download (Android)

Get the APK from the [Releases](../../releases) page. Allow "install unknown apps" when prompted.

## Install on iPhone

Builds come from the **iOS build** GitHub Actions workflow (`.github/workflows/ios.yml`). It runs on a macOS runner on every `v*` tag, or on demand from the Actions tab. There are three routes:

| Route | Apple account | Lasts | What the participant does |
|---|---|---|---|
| **Sideload, unsigned IPA** (always built) | Participant's own free Apple ID | **7 days**, then re-sign | Installs [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io) on a Windows/Mac computer, connects the iPhone, signs `allele-collect-unsigned.ipa` with their Apple ID, then trusts the developer profile under *Settings › General › VPN & Device Management*. Developer Mode must be on (iOS 16+). |
| **Ad hoc** (repo variable `IOS_ADHOC=true`) | Allele's paid Developer account | Up to 1 year | Sends Allele their iPhone's **UDID**. Allele adds it to the Ad Hoc profile and re-runs the workflow; the participant installs `allele-collect-adhoc.ipa` (for example with Apple Configurator, Sideloadly, or an install link). Up to 100 iPhones per year. |
| **TestFlight** (repo variable `IOS_TESTFLIGHT=true`) | Allele's paid Developer account | 90 days per build | Installs the TestFlight app and taps the invite link. No computer or UDID needed. |

The 7-day limit belongs to the **free Apple ID** route. UDIDs only matter for the paid ad hoc route. Signing secrets are described at the top of the workflow and are stored in the `appstore` environment, never in the repository. The signing step (`ios/ci/sign_and_export.sh`) generates the export options from the provisioning profile.

## Build

Requires Flutter (stable channel, Dart ≥ 3.13).

```bash
flutter pub get
flutter test
flutter build apk --release          # Android
flutter build ipa --release          # iOS — macOS with Xcode only
```

### iOS notes (for the iOS developer)

| Setting | Value |
|---|---|
| Bundle ID | `com.allelejeans.collect` |
| Display name | Allele Collect |
| Minimum iOS | 15.5 (required by Google ML Kit pose detection) |
| Podfile | `ios/Podfile` (platform 15.5) |

- `Info.plist` already contains the camera usage text, plus `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`. Exports appear in the **Files** app under *On My iPhone › Allele Collect*, and can also be sent with the share sheet.
- No platform channel is needed on iOS. Hardware details fall back to defaults, and the video is exported raw. The Android-only `HardwareProfiler.kt` just adds lens intrinsics to the export.
- CI: `.github/workflows/ios.yml` (GitHub Actions, macOS runner; see "Install on iPhone"). `codemagic.yaml` is an alternative for Codemagic. Building locally in Xcode with your own signing works too.
- Test on physical devices: Google ML Kit pose detection does not run on the iOS simulator.

## Export layout

```
PARTICIPANT_ID/
  meta.json            height, weight, tape table, flags
  measurements.csv     number,id,label,tape_height_cm,relaxed_cm,snug_cm,note
  capture.json         phone tilt (gravity) log, lens info, pose keypoints
  front.jpg  side.jpg  front_annotated.jpg  side_annotated.jpg
  turn.mp4
  consent/             signed agreements (JSON + signature PNG + the exact text signed)
  contact/contact.json kept separate; never part of the dataset
```

## Legal

The agreements in `assets/legal/` are drafts pending attorney review. The app refuses to let anyone sign a document that still contains a "DECIDE BEFORE USE" marker.
