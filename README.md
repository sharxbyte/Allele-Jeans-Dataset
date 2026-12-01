# Allele Collect

A Flutter app for collecting a consented body-measurement dataset for Allele Jeans (contact: Administrator@allelejeans.com).

These were programmed using Visual Studio Code, with the assistance of Claude Code.

Several people can use one phone without a PIN. The app opens on "Who is being scanned?", where you pick someone or add a new person. Each person signs once and can then make any number of dated submissions: different days, different clothing, or several in one session. A new submission never replaces an earlier one.

For each submission, the person:
1. Confirms (the first time) that they are 18 or older and are the person being scanned.
2. Signs the **Training Data Consent**, and optionally the **Dataset Licence and Trust Agreement** (`assets/legal/`).
3. Enters contact details.
4. Takes a front photo, a side photo and a ~22-second turning video, with the phone on a tripod and spoken guidance.
5. Gets the photos back with numbered yellow guide lines at each tape site, and fills in the tape table: body height, clothing worn, plus for each site the tape height, a relaxed reading and a snug reading. An advisory sanity check compares the numbers with the person's previous submission, allowing for the time between them; it adds a note and never blocks.
6. Saves a folder and a `.zip`, then uploads it to Allele's Google Drive automatically (only with a signed training consent). The app shows the size first and asks before using mobile data. The `.zip` can also be shared manually.

This build has **no sign-in and no encryption**: exports are plain files meant to be sent to Allele.

> **Not open source.** This is a test distribution for gathering training data only. All rights reserved (see [LICENSE](LICENSE)); building or distributing it requires written authorisation from Allele Jeans Company.

## Download (Android)

Get the APK from the [Releases](../../releases) page. Allow "install unknown apps" when prompted.

## Install on iPhone

iPhone testers build their own copy on a Mac with Apple's Xcode, signed with their own **free Apple developer account** (their Apple ID with Apple's developer terms accepted; no fee). No iPhone app file is published here, because a copy has to be signed for each person's own iPhone.

1. Download the **iPhone self-build kit**: [allele-collect-iphone-kit.zip](https://github.com/sharxbyte/Allele-Jeans-Dataset/releases/latest/download/allele-collect-iphone-kit.zip). It contains the app source, the Xcode project, an installer script, the instructions and the upload settings.
2. Follow [iPhone-sideload-instructions.txt](iPhone-sideload-instructions.txt), also included in the kit as `READ ME FIRST`:
   - install Xcode from the Mac App Store;
   - run `Install Allele Collect.command`. It installs Flutter (Google's app toolkit, which Xcode needs for this app) and CocoaPods, gives the copy its own app identifier, opens Xcode once to choose the "(Personal Team)", then builds and installs on the plugged-in iPhone.
3. On the iPhone, turn on Developer Mode, and trust the developer under *Settings › General › VPN & Device Management*.
4. Every 7 days (the free account's limit), run the installer again.

A Mac with Apple silicon (M1 or newer), or a late Intel Mac that runs macOS Tahoe, is required for the current Xcode.

**For maintainers:** `.github/workflows/ios.yml` runs only by hand. Its unsigned job is a compile check. Its ad hoc and TestFlight jobs need a paid Apple Developer account (secrets listed in the workflow, stored in the `appstore` environment) and are off unless `IOS_ADHOC` / `IOS_TESTFLIGHT` are set. `mac-bundle-check.yml` tests the kit's installer on a clean macOS runner.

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

## Automatic upload and the dataset

- **Upload intake:** `server/` contains a Google Apps Script. You deploy it once in the Google account that should own the data; see [server/README.md](server/README.md) for setup, safety and cost. Builds receive its URL with `--dart-define=ALLELE_UPLOAD_URL=…` (and optionally `ALLELE_UPLOAD_KEY`). Without a URL, automatic upload is off.
- **Drive layout:** `Allele Collect/dataset/subjects/<person>/<submission>/` holds images, video and labels, plus an index Google Sheet with one label row per submission. `Allele Collect/private/` holds consents and contacts, which are never part of the dataset.
- **Labelled dataset:** `python tools/build_dataset.py "<Drive>/Allele Collect/dataset/subjects" [zips/] -o out --frames 36` writes `labels.csv` (one row per submission), `labels_long.csv`, `people.csv`, `splits.csv` (train/val/test by person, so the same person never appears in two splits), `qc_report.csv` (including advisory sanity notes) and `subjects/<person>/<submission>/`. It accepts synced Drive folders and shared `.zip` files.

## Export layout

```
PARTICIPANT_ID/SUBMISSION_ID/
  meta.json            ids, timestamp, clothing, height, weight, tape table, sanity note
  measurements.csv     number,id,label,tape_height_cm,relaxed_cm,snug_cm,note
  capture.json         phone tilt (gravity) log, lens info, pose keypoints
  front.jpg  side.jpg  front_annotated.jpg  side_annotated.jpg
  turn.mp4
  consent/             signed agreements (JSON + signature PNG + the exact text signed)
  contact/contact.json kept separate; never part of the dataset
```

## Legal

The agreements in `assets/legal/` are drafts pending attorney review. The app refuses to let anyone sign a document that still contains a "DECIDE BEFORE USE" marker.
