# Upload intake: Google Drive via Apps Script

Participants' phones send their submission straight into **your** Google Drive.

## How it stays safe

- The script runs as you. The app holds no Google password, key or token.
- For each file, the app asks the script for a **one-time upload link**. Google ties that link to one new file in one intake folder, and it expires after about a week. The app sends the file bytes directly to Google Drive using that link.
- Through this endpoint, nobody can **read, list, download, change or delete** anything. The only thing a caller can do is add files with allowed names (`meta.json`, `turn.mp4`, …) for a well-formed participant ID, up to 600 MB each.
- Your Drive and the `Allele Collect` folder are **not shared** with anyone.
- An optional shared key (`UPLOAD_KEY`) blocks random callers. Anyone who unpacks the app could find it, so treat it as a spam filter, not a password. Worst case, someone uploads junk files into the intake folder, which you can delete.

## Storage guard

- **Before a submission starts,** the app asks whether the whole submission fits. If it doesn't, nothing is uploaded, so you never get half-finished submissions. The participant sees "Allele's storage is full right now…", and the submission stays on their phone. The app offers it again each time it opens.
- **Every file is checked again** when its upload starts, in case several phones upload at once.
- **Reserve:** 1 GB is kept free for Gmail and Photos. Change it with the script property `RESERVE_MB`.
- **Email warnings** go to the script owner's address, at most every 12 hours, when:
  - free space above the reserve drops below 2 GB (change with `WARN_BELOW_MB`), or
  - an upload is refused.
- On Google Workspace with pooled storage, Google may report no per-user limit. The guard then allows uploads, and your admin console shows the pool's usage.

## Possible-spam alert

When one participant ID has more than `SPAM_THRESHOLD` complete submissions (default 10), the script emails `ALERT_EMAIL`, and again every 10 more. It never blocks or deletes anything: repeat submissions from the same person (different days or clothing) are wanted. The alert is just a prompt to look.

## Cost

| | Free Gmail | Google Workspace |
|---|---|---|
| Apps Script | Free | Included in every plan |
| Storage | 15 GB, shared with Gmail and Photos | 30 GB per user (Business Starter) up to 2 TB+ (Standard and above) |
| Calls per day ("URL Fetch" quota) | 20,000 | 100,000 |

Each participant makes about 15 calls and is about 40–100 MB, so 200 participants is roughly 8–20 GB of storage. The only possible cost is extra storage.

**Workspace accounts:** the admin console must allow Apps Script web apps to be accessed by "Anyone". If the option is missing in step 4, look in *Admin console › Apps › Google Workspace › Drive and Docs › Sharing settings*. Allowing sharing outside your organisation also enables "Anyone" web apps.

## Set up (about 5 minutes)

1. Go to <https://script.google.com>, signed in as the account that should own the data, and choose **New project**. Name it `Allele Collect intake`.
2. Replace the contents of `Code.gs` with [`apps_script/Code.gs`](apps_script/Code.gs).
3. Open **Project Settings** (gear icon):
   - Tick **Show "appsscript.json" manifest file in editor**, then replace that file's contents with [`apps_script/appsscript.json`](apps_script/appsscript.json).
   - Optional but recommended: under **Script properties**, add `UPLOAD_KEY` with a long random value.
   - Optional: `RESERVE_MB` (space to keep free, default `1024`) and `WARN_BELOW_MB` (low-space email threshold, default `2048`).
   - Optional: `ALERT_EMAIL`, where warnings go (default: this Google account). It must be a real inbox: GitHub `…@users.noreply.github.com` addresses do not receive mail. Also `SPAM_THRESHOLD` (default `10`, see below).
4. Choose **Deploy › New deployment**, click the gear, and select **Web app**:
   - *Execute as:* **Me**
   - *Who has access:* **Anyone**

   Click **Deploy**, then **Authorize access**. The script asks to manage Drive files, edit Sheets, connect to Google's upload service, send email as you (only for the storage warnings) and see your email address (to know where to send them). Google will warn that the app is unverified, because it's your own script. Click *Advanced › Go to Allele Collect intake*, then **Allow**.
5. Copy the **Web app URL** (ending in `/exec`).
6. Check it works: open the URL in a browser. It should show `{"ok":true,"service":"allele-collect-upload"}`.
7. Give the URL, and the key if you set one, to whoever builds the app. They are passed in at build time, not stored in the code:
   ```bash
   flutter build apk --release --dart-define=ALLELE_UPLOAD_URL=https://script.google.com/macros/s/…/exec --dart-define=ALLELE_UPLOAD_KEY=…
   ```
   For the GitHub Actions iOS build, add repository secrets `ALLELE_UPLOAD_URL` and `ALLELE_UPLOAD_KEY`.

Without a URL the app still works: participants share the `.zip` manually.

**Updating the script later:** use *Deploy › Manage deployments › Edit › Version: New version*, which keeps the same URL. *New deployment* would create a new URL.

## What appears in Drive

```
Allele Collect/
  dataset/
    Allele Collect index                 Google Sheet: one row per submission (labels, clothing, files_complete)
    subjects/P1A2B3C/                    one folder per person…
      S20261130T153012-AB12/             …and one per dated submission (never replaced by a later one):
                                         meta.json, measurements.csv, capture.json, front.jpg, side.jpg,
                                         front_annotated.jpg, side_annotated.jpg, turn.mp4
  private/                               personal data, never part of the dataset
    consent/P1A2B3C/S20261130T153012-AB12/   signed agreements, signature images, exact text signed
    contacts/P1A2B3C.json                latest contact details
```

To build a training dataset, download `Allele Collect/dataset` (or sync it with Google Drive for desktop) and run `tools/build_dataset.py`.
