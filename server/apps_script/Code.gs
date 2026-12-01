/**
 * Allele Collect — upload intake (Google Apps Script web app).
 *
 * Deploy under the Google account that should own the data (see server/README.md).
 * The app never receives Google credentials. For each file it asks this script
 * for a one-time Drive "resumable upload" URL bound to one target file, then
 * sends the bytes directly to Google Drive. Callers can only add files to the
 * intake folders; nothing can be read or listed through this endpoint.
 *
 * A person (PID) can make many dated submissions (SID); a submission never
 * replaces another. Only a retry of the same submission replaces its own files.
 *
 * Drive layout (created on first use):
 *   Allele Collect/
 *     dataset/
 *       Allele Collect index         (Google Sheet: one row of labels per submission)
 *       subjects/<PID>/<SID>/        meta.json, measurements.csv, capture.json,
 *                                    front.jpg, side.jpg, *_annotated.jpg, turn.mp4
 *     private/                       never part of the dataset
 *       consent/<PID>/<SID>/         signed agreements + signature images
 *       contacts/<PID>.json          latest contact details
 */

const ROOT_NAME = 'Allele Collect';
const MAX_BYTES = 600 * 1024 * 1024;
const PID_RE = /^P[0-9A-F]{6}$/;
const SID_RE = /^S\d{8}T\d{6}-[0-9A-F]{4}$/;
const DATASET_FILES = [
  'meta.json', 'measurements.csv', 'capture.json',
  'front.jpg', 'side.jpg', 'front_annotated.jpg', 'side_annotated.jpg', 'turn.mp4',
];
const REQUIRED_FILES = ['meta.json', 'measurements.csv', 'capture.json', 'front.jpg', 'side.jpg', 'turn.mp4'];
const CONSENT_RE = /^consent\/((training_consent|dataset_trust_agreement)\.(json|md)|signature_(training_consent|dataset_trust_agreement)\.png)$/;
const MIME = { json: 'application/json', csv: 'text/csv', jpg: 'image/jpeg', png: 'image/png', mp4: 'video/mp4', md: 'text/markdown' };

// Storage guard. Space kept free for the account's other uses (Gmail, Photos);
// override with script property RESERVE_MB. The owner is emailed when free
// space falls below WARN_BELOW_MB (script property, default 2048) or an upload
// is refused, at most every WARN_EVERY_HOURS.
const DEFAULT_RESERVE_MB = 1024;
const DEFAULT_WARN_BELOW_MB = 2048;
const WARN_EVERY_HOURS = 12;
const MB = 1024 * 1024;

// Possible-spam alert: when one person has more complete submissions than
// SPAM_THRESHOLD (script property, default 10), email ALERT_EMAIL (script
// property; defaults to this Google account) — again every further 10. Advisory
// only: nothing is blocked or deleted.
const DEFAULT_SPAM_THRESHOLD = 10;

function doGet() {
  return json_({ ok: true, service: 'allele-collect-upload' });
}

function doPost(e) {
  try {
    const req = JSON.parse(e.postData.contents);
    const key = PropertiesService.getScriptProperties().getProperty('UPLOAD_KEY');
    if (key && req.key !== key) return json_({ ok: false, error: 'unauthorised' });
    if (!PID_RE.test(req.pid || '')) return json_({ ok: false, error: 'bad participant id' });
    if (!SID_RE.test(req.sid || '')) return json_({ ok: false, error: 'bad submission id' });
    if (req.action === 'check') return json_(check_(Number(req.total)));
    if (req.action === 'start') return json_(start_(req));
    if (req.action === 'finalize') return json_(finalize_(req));
    return json_({ ok: false, error: 'unknown action' });
  } catch (err) {
    return json_({ ok: false, error: String(err) });
  }
}

/** Storage the uploads may still use, in bytes (Infinity when Google reports no limit). */
function spaceLeft_() {
  const limit = DriveApp.getStorageLimit();
  if (!(limit > 0)) return Infinity; // e.g. pooled Workspace storage: no per-user figure
  const reserve = Number(PropertiesService.getScriptProperties().getProperty('RESERVE_MB') || DEFAULT_RESERVE_MB) * MB;
  return limit - DriveApp.getStorageUsed() - reserve;
}

/** Called before a submission starts: refuses if the whole submission will not fit. */
function check_(total) {
  if (!(total >= 0)) return { ok: false, error: 'bad size' };
  const left = spaceLeft_();
  if (total > left) {
    warnOwner_('An upload of ' + Math.ceil(total / MB) + ' MB was refused: only ' + Math.max(0, Math.floor(left / MB)) +
      ' MB is free above the reserve. Submissions wait on participants\' phones until space is freed.');
    return { ok: false, error: 'storage_full', code: 'storage_full' };
  }
  return { ok: true, freeMb: left === Infinity ? null : Math.floor(left / MB) };
}

function alertAddress_() {
  return PropertiesService.getScriptProperties().getProperty('ALERT_EMAIL') || Session.getEffectiveUser().getEmail();
}

/** Complete submissions recorded for one person in the index sheet. */
function completeSubmissions_(pid) {
  const sh = index_();
  const last = sh.getLastRow();
  if (last < 2) return 0;
  const headers = sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0];
  const pCol = headers.indexOf('participant_id'), fCol = headers.indexOf('files_complete');
  if (pCol < 0 || fCol < 0) return 0;
  const rows = sh.getRange(2, 1, last - 1, headers.length).getValues();
  return rows.filter(function (r) { return r[pCol] === pid && r[fCol] === 'yes'; }).length;
}

/** Emails a possible-spam alert when a person passes the threshold (then every +10). */
function spamCheck_(pid) {
  try {
    const props = PropertiesService.getScriptProperties();
    const limit = Number(props.getProperty('SPAM_THRESHOLD') || DEFAULT_SPAM_THRESHOLD);
    const n = completeSubmissions_(pid);
    if (n <= limit) return;
    const key = 'SPAM_ALERTED_' + pid;
    const alerted = Number(props.getProperty(key) || 0);
    if (alerted && n < alerted + 10) return;
    props.setProperty(key, String(n));
    MailApp.sendEmail(alertAddress_(), 'Allele Collect: possible spam from ' + pid,
      'Participant ' + pid + ' now has ' + n + ' complete submissions (alert threshold: ' + limit + ').\n\n' +
      'Nothing was blocked. Review Allele Collect/dataset/subjects/' + pid + '/ and the index sheet; ' +
      'delete submissions that look invalid. Next alert for this participant at ' + (n + 10) + ' submissions.');
  } catch (err) {
    console.warn('spam alert failed: ' + err);
  }
}

/** Emails the owner (throttled). Failures here never block uploads. */
function warnOwner_(message) {
  try {
    const props = PropertiesService.getScriptProperties();
    const last = Number(props.getProperty('LAST_WARNING_MS') || 0);
    if (Date.now() - last < WARN_EVERY_HOURS * 3600 * 1000) return;
    props.setProperty('LAST_WARNING_MS', String(Date.now()));
    MailApp.sendEmail(alertAddress_(), 'Allele Collect: Google Drive storage', message +
      '\n\nFree space by deleting files, moving finished submissions elsewhere, or adding Google One storage.');
  } catch (err) {
    console.warn('warning email failed: ' + err);
  }
}

/** Returns a resumable upload URL for one file of one participant. */
function start_(req) {
  const size = Number(req.size);
  if (!(size >= 0 && size <= MAX_BYTES)) return { ok: false, error: 'bad size' };
  // Backstop when several phones upload at once.
  if (size > spaceLeft_()) return check_(size);
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  let t;
  try {
    t = target_(req.pid, req.sid, String(req.path || ''));
    if (!t) return { ok: false, error: 'file not accepted: ' + req.path };
    // Retrying the same submission replaces its own copy; other submissions live
    // in other folders and are never touched.
    const old = t.folder.getFilesByName(t.name);
    while (old.hasNext()) old.next().setTrashed(true);
  } finally {
    lock.releaseLock();
  }
  const ext = t.name.split('.').pop().toLowerCase();
  const mime = MIME[ext] || 'application/octet-stream';
  const resp = UrlFetchApp.fetch(
    'https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&supportsAllDrives=true',
    {
      method: 'post',
      contentType: 'application/json; charset=UTF-8',
      headers: {
        Authorization: 'Bearer ' + ScriptApp.getOAuthToken(),
        'X-Upload-Content-Type': mime,
        'X-Upload-Content-Length': String(size),
      },
      payload: JSON.stringify({ name: t.name, parents: [t.folder.getId()], mimeType: mime }),
      muteHttpExceptions: true,
    });
  if (resp.getResponseCode() !== 200) {
    return { ok: false, error: 'drive ' + resp.getResponseCode() + ': ' + resp.getContentText().slice(0, 300) };
  }
  const h = resp.getAllHeaders();
  const url = h['Location'] || h['location'];
  if (!url) return { ok: false, error: 'no upload url' };
  return { ok: true, uploadUrl: url };
}

/** Checks the participant's files and writes their label row to the index sheet. */
function finalize_(req) {
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const folder = sub_(root_(), ['dataset', 'subjects', req.pid, req.sid]);
    const have = {};
    const it = folder.getFiles();
    while (it.hasNext()) have[it.next().getName()] = true;
    const missing = REQUIRED_FILES.filter(function (n) { return !have[n]; });
    const row = { participant_id: req.pid, submission_id: req.sid, uploaded_at: new Date().toISOString(), files_complete: missing.length === 0 ? 'yes' : 'missing: ' + missing.join(' ') };
    const summary = req.summary || {};
    Object.keys(summary).forEach(function (k) {
      if (/^[a-z0-9_]+$/i.test(k) && k !== 'participant_id' && k !== 'submission_id') row[k] = summary[k];
    });
    upsertRow_(row);
    if (missing.length === 0) spamCheck_(req.pid);
    const left = spaceLeft_();
    const warnBelow = Number(PropertiesService.getScriptProperties().getProperty('WARN_BELOW_MB') || DEFAULT_WARN_BELOW_MB) * MB;
    if (left < warnBelow) {
      warnOwner_('Google Drive is getting full: ' + Math.max(0, Math.floor(left / MB)) + ' MB left above the reserve ' +
        '(about ' + Math.max(0, Math.floor(left / (80 * MB))) + ' more submissions).');
    }
    return { ok: true, missing: missing };
  } finally {
    lock.releaseLock();
  }
}

function target_(pid, sid, path) {
  const root = root_();
  if (DATASET_FILES.indexOf(path) >= 0) return { folder: sub_(root, ['dataset', 'subjects', pid, sid]), name: path };
  if (CONSENT_RE.test(path)) return { folder: sub_(root, ['private', 'consent', pid, sid]), name: path.split('/')[1] };
  if (path === 'contact/contact.json') return { folder: sub_(root, ['private', 'contacts']), name: pid + '.json' };
  return null;
}

function root_() {
  const props = PropertiesService.getScriptProperties();
  const id = props.getProperty('ROOT_FOLDER_ID');
  if (id) return DriveApp.getFolderById(id);
  const found = DriveApp.getRootFolder().getFoldersByName(ROOT_NAME);
  const folder = found.hasNext() ? found.next() : DriveApp.getRootFolder().createFolder(ROOT_NAME);
  props.setProperty('ROOT_FOLDER_ID', folder.getId());
  return folder;
}

function sub_(parent, names) {
  let f = parent;
  names.forEach(function (n) {
    const it = f.getFoldersByName(n);
    f = it.hasNext() ? it.next() : f.createFolder(n);
  });
  return f;
}

function index_() {
  const props = PropertiesService.getScriptProperties();
  const id = props.getProperty('INDEX_SHEET_ID');
  if (id) return SpreadsheetApp.openById(id).getSheets()[0];
  const ss = SpreadsheetApp.create('Allele Collect index');
  DriveApp.getFileById(ss.getId()).moveTo(sub_(root_(), ['dataset']));
  props.setProperty('INDEX_SHEET_ID', ss.getId());
  const sh = ss.getSheets()[0];
  sh.getRange(1, 1, 1, 4).setValues([['submission_id', 'participant_id', 'uploaded_at', 'files_complete']]);
  sh.setFrozenRows(1);
  return sh;
}

/** One row per submission (keyed by submission_id in column A); new label columns are appended as they appear. */
function upsertRow_(row) {
  const sh = index_();
  let headers = sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0];
  const add = Object.keys(row).filter(function (k) { return headers.indexOf(k) < 0; });
  if (add.length) {
    sh.getRange(1, headers.length + 1, 1, add.length).setValues([add]);
    headers = headers.concat(add);
  }
  const values = headers.map(function (h) { return row[h] === undefined || row[h] === null ? '' : row[h]; });
  const last = sh.getLastRow();
  let r = -1;
  if (last >= 2) {
    const ids = sh.getRange(2, 1, last - 1, 1).getValues();
    for (let i = 0; i < ids.length; i++) if (ids[i][0] === row.submission_id) { r = i + 2; break; }
  }
  if (r < 0) r = last + 1;
  sh.getRange(r, 1, 1, values.length).setValues([values]);
}

function json_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
