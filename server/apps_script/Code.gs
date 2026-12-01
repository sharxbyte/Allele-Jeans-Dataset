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
    if (req.action === 'start') return json_(start_(req));
    if (req.action === 'finalize') return json_(finalize_(req));
    return json_({ ok: false, error: 'unknown action' });
  } catch (err) {
    return json_({ ok: false, error: String(err) });
  }
}

/** Returns a resumable upload URL for one file of one participant. */
function start_(req) {
  const size = Number(req.size);
  if (!(size >= 0 && size <= MAX_BYTES)) return { ok: false, error: 'bad size' };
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
