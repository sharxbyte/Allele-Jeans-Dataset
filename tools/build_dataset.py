#!/usr/bin/env python3
"""Build a labelled dataset directory from Allele Collect submissions.

A person (participant_id, P…) can make many dated submissions (submission_id,
S<yyyymmdd>T<hhmmss>-XXXX): different days, clothing, or several in one day.
Every submission is kept; nothing is filtered out. A sanity check compares each
submission with the same person's previous one and only *notes* changes larger
than the time between them makes likely.

Inputs: any mix of
  - the Drive folder  "Allele Collect/dataset/subjects"  (synced or downloaded),
  - exported submission folders, or
  - .zip files shared from the app.
Every folder containing a meta.json is one submission.

Output (default ./allele_dataset_<date>):
  labels.csv              one row per submission: ids, timestamp, clothing, body
                          info, and every landmark's tape_height / relaxed / snug (cm)
  labels_long.csv         one row per submission x landmark
  people.csv              one row per person: number of submissions, first/last date
  splits.csv              train/val/test by PERSON (all of a person's
                          submissions share a split), stable hash of the ID
  qc_report.csv           missing files, implausible values, sanity notes
  subjects/<PID>/<SID>/   images, video and label files (copied)
  frames/<PID>/<SID>/     optional: N frames from turn.mp4 (--frames N)
  README.md               schema

Consent and contact files are never copied: the dataset holds no names or
contact details. Standard library only (frame extraction needs opencv-python).

Usage:
  python tools/build_dataset.py "G:/My Drive/Allele Collect/dataset/subjects" more_zips/ -o out/ --frames 36
"""
import argparse
import csv
import datetime as dt
import hashlib
import json
import shutil
import sys
import tempfile
import zipfile
from collections import defaultdict
from pathlib import Path

DATA_FILES = ["meta.json", "measurements.csv", "capture.json", "front.jpg", "side.jpg",
              "front_annotated.jpg", "side_annotated.jpg", "turn.mp4"]
REQUIRED = ["meta.json", "measurements.csv", "front.jpg", "side.jpg", "turn.mp4"]
ID_COLS = ["participant_id", "submission_id", "submission_date", "sequence", "clothing", "consistency_flag"]
BODY_COLS = ["height_cm", "weight_kg", "sex", "stickers_used", "dataset_trust_member", "app_version", "exported_at"]

# Expected maximum change between two submissions of one adult, given the time
# between them (same limits as the app; advisory only).
WEIGHT_NOISE_KG, WEIGHT_PER_WEEK_KG = 2.0, 1.0
GIRTH_NOISE_CM, GIRTH_PER_WEEK_CM = 3.0, 1.5
HEIGHT_NOISE_CM = 2.0
SANITY_GIRTHS = ["waist_natural_circ", "highhip_circ", "hip_circ", "allele_navel_circ"]


def _unzip(path, scratch):
    dest = scratch / f"{path.stem}_{hashlib.sha1(str(path).encode()).hexdigest()[:8]}"
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():  # refuse path traversal
            if n.startswith(("/", "\\")) or ".." in Path(n).parts:
                raise SystemExit(f"unsafe path in {path}: {n}")
        z.extractall(dest)
    return dest


def find_submissions(inputs, scratch):
    """Returns [(pid, sid, folder, meta)]. A submission found twice (e.g. on
    Drive and in a zip) is counted once, keeping the latest export."""
    candidates = []
    for raw in inputs:
        p = Path(raw)
        roots = []
        if p.is_file() and p.suffix.lower() == ".zip":
            roots.append(_unzip(p, scratch))
        elif p.is_dir():
            roots.append(p)
            roots += [_unzip(z, scratch) for z in p.rglob("*.zip")]
        else:
            print(f"skip {p}: not a folder or .zip", file=sys.stderr)
        for r in roots:
            candidates += [m.parent for m in r.rglob("meta.json")]
    seen = {}
    for folder in candidates:
        try:
            meta = json.loads((folder / "meta.json").read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as e:
            print(f"skip {folder}: unreadable meta.json ({e})", file=sys.stderr)
            continue
        pid = meta.get("participant_id") or folder.parent.name
        # v1 exports had one submission per person and no submission id.
        sid = meta.get("submission_id") or f"S-v1-{meta.get('started_at') or meta.get('exported_at') or folder.name}"
        sid = sid.replace(":", "").replace("/", "-")
        key = (pid, sid)
        if key in seen and str(meta.get("exported_at", "")) <= str(seen[key][1].get("exported_at", "")):
            continue
        seen[key] = (folder, meta)
    return [(pid, sid, f, m) for (pid, sid), (f, m) in sorted(seen.items())]


def split_of(pid, val=0.1, test=0.1):
    h = int(hashlib.sha1(pid.encode()).hexdigest()[:8], 16) / 0xFFFFFFFF
    return "test" if h < test else ("val" if h < test + val else "train")


def num(v):
    try:
        return None if v in (None, "") else float(v)
    except (TypeError, ValueError):
        return None


def when(meta):
    for k in ("submission_date", "started_at", "exported_at"):
        try:
            return dt.datetime.fromisoformat(str(meta.get(k)))
        except (TypeError, ValueError):
            continue
    return None


def girths(meta):
    out = {}
    for r in meta.get("rows") or []:
        if r.get("id") in SANITY_GIRTHS:
            v = num(r.get("relaxed_cm")) if num(r.get("relaxed_cm")) is not None else num(r.get("snug_cm"))
            if v is not None:
                out[r["id"]] = v
    return out


def sanity_notes(prev, cur):
    """Changes beyond what the time between two submissions makes likely."""
    t0, t1 = when(prev), when(cur)
    if t0 is None or t1 is None:
        return []
    weeks = min(abs((t1 - t0).total_seconds()) / (7 * 86400), 520)
    notes = []
    h0, h1 = num(prev.get("height_cm")), num(cur.get("height_cm"))
    if h0 is not None and h1 is not None and abs(h1 - h0) > HEIGHT_NOISE_CM:
        notes.append(f"sanity: height {h1 - h0:+.1f} cm vs previous submission")
    w0, w1 = num(prev.get("weight_kg")), num(cur.get("weight_kg"))
    lim = WEIGHT_NOISE_KG + WEIGHT_PER_WEEK_KG * weeks
    if w0 is not None and w1 is not None and abs(w1 - w0) > lim:
        notes.append(f"sanity: weight {w1 - w0:+.1f} kg in {weeks:.1f} weeks (expected within ±{lim:.1f})")
    g0, g1 = girths(prev), girths(cur)
    lim = GIRTH_NOISE_CM + GIRTH_PER_WEEK_CM * weeks
    for k in g1:
        if k in g0 and abs(g1[k] - g0[k]) > lim:
            notes.append(f"sanity: {k} {g1[k] - g0[k]:+.1f} cm in {weeks:.1f} weeks (expected within ±{lim:.1f})")
    return notes


def qc(folder, meta, rows):
    issues = []
    for f in REQUIRED:
        if not (folder / f).exists():
            issues.append(f"missing {f}")
    h = num(meta.get("height_cm"))
    if h is None:
        issues.append("no body height")
    elif not 120 <= h <= 220:
        issues.append(f"body height {h} cm implausible (inches entered as cm?)")
    for r in rows:
        relaxed, snug, th = num(r.get("relaxed_cm")), num(r.get("snug_cm")), num(r.get("tape_height_cm"))
        lab = r.get("id")
        if relaxed is not None and not 15 <= relaxed <= 250:
            issues.append(f"{lab}: relaxed {relaxed} cm implausible (inches entered as cm?)")
        if snug is not None and relaxed is not None and snug > relaxed + 1.0:
            issues.append(f"{lab}: snug {snug} > relaxed {relaxed}")
        if th is not None and h is not None and not 0 < th < h:
            issues.append(f"{lab}: tape height {th} outside 0..body height")
    return issues


def extract_frames(video, out_dir, n):
    try:
        import cv2  # noqa: WPS433
    except ImportError:
        print("frames skipped: pip install opencv-python", file=sys.stderr)
        return 0
    cap = cv2.VideoCapture(str(video))
    total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT)) or 0
    if total <= 0:
        return 0
    out_dir.mkdir(parents=True, exist_ok=True)
    written = 0
    for i in range(n):
        cap.set(cv2.CAP_PROP_POS_FRAMES, int(i * total / n))
        ok, frame = cap.read()
        if ok:
            cv2.imwrite(str(out_dir / f"frame_{i:03d}.jpg"), frame, [cv2.IMWRITE_JPEG_QUALITY, 92])
            written += 1
    cap.release()
    return written


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="folders and/or .zip files")
    ap.add_argument("-o", "--out", default=f"allele_dataset_{dt.date.today():%Y%m%d}")
    ap.add_argument("--frames", type=int, default=0, help="extract N evenly spaced frames from each turn.mp4")
    ap.add_argument("--no-video", action="store_true", help="do not copy turn.mp4 (smaller dataset)")
    args = ap.parse_args()

    out = Path(args.out)
    if out.exists() and any(out.iterdir()):
        raise SystemExit(f"{out} exists and is not empty")
    (out / "subjects").mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory() as tmp:
        subs = find_submissions(args.inputs, Path(tmp))
        if not subs:
            raise SystemExit("no submissions found (looked for meta.json)")
        landmarks, wide, long_rows, qc_rows = [], [], [], []
        by_person = defaultdict(list)
        for pid, sid, folder, meta in subs:
            by_person[pid].append((sid, meta))
            rows = meta.get("rows") or []
            for r in rows:
                if r.get("id") and r["id"] not in landmarks:
                    landmarks.append(r["id"])
            dest = out / "subjects" / pid / sid
            dest.mkdir(parents=True, exist_ok=True)
            for f in DATA_FILES:
                if f == "turn.mp4" and args.no_video:
                    continue
                if (folder / f).exists():
                    shutil.copy2(folder / f, dest / f)
            if args.frames and (folder / "turn.mp4").exists():
                extract_frames(folder / "turn.mp4", out / "frames" / pid / sid, args.frames)
            t = when(meta)
            rec = {"participant_id": pid, "submission_id": sid, "submission_date": t.isoformat() if t else "",
                   "sequence": meta.get("sequence", ""), "clothing": meta.get("clothing", ""),
                   "consistency_flag": meta.get("consistency_flag", ""), **{c: meta.get(c) for c in BODY_COLS}}
            for r in rows:
                for k in ("tape_height_cm", "relaxed_cm", "snug_cm"):
                    rec[f"{r['id']}__{k}"] = r.get(k)
                long_rows.append({"participant_id": pid, "submission_id": sid, "landmark": r.get("id"), "label": r.get("label"),
                                  "tape_height_cm": r.get("tape_height_cm"), "relaxed_cm": r.get("relaxed_cm"),
                                  "snug_cm": r.get("snug_cm"), "note": r.get("note", "")})
            wide.append(rec)
            for issue in qc(folder, meta, rows):
                qc_rows.append({"participant_id": pid, "submission_id": sid, "issue": issue})

        # Per-person timeline: advisory sanity notes, people summary, splits.
        people, splits = [], []
        for pid, items in sorted(by_person.items()):
            items.sort(key=lambda x: (when(x[1]) or dt.datetime.min, x[0]))
            for (_, prev), (sid, cur) in zip(items, items[1:]):
                for n in sanity_notes(prev, cur):
                    qc_rows.append({"participant_id": pid, "submission_id": sid, "issue": n})
            dates = [when(m) for _, m in items if when(m)]
            people.append({"participant_id": pid, "submissions": len(items),
                           "first": min(dates).isoformat() if dates else "", "last": max(dates).isoformat() if dates else "",
                           "clothing": "; ".join(sorted({m.get("clothing", "") for _, m in items} - {""})),
                           "split": split_of(pid)})
            splits += [{"participant_id": pid, "submission_id": sid, "split": split_of(pid)} for sid, _ in items]

    cols = ID_COLS + BODY_COLS + [f"{l}__{k}" for l in landmarks for k in ("tape_height_cm", "relaxed_cm", "snug_cm")]

    def write(name, fields, data):
        with open(out / name, "w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=fields, extrasaction="ignore")
            w.writeheader()
            w.writerows(data)

    write("labels.csv", cols, wide)
    write("labels_long.csv", ["participant_id", "submission_id", "landmark", "label", "tape_height_cm", "relaxed_cm", "snug_cm", "note"], long_rows)
    write("people.csv", ["participant_id", "submissions", "first", "last", "clothing", "split"], people)
    write("splits.csv", ["participant_id", "submission_id", "split"], splits)
    write("qc_report.csv", ["participant_id", "submission_id", "issue"], qc_rows)
    counts = {s: sum(1 for x in people if x["split"] == s) for s in ("train", "val", "test")}
    (out / "README.md").write_text(
        f"# Allele body dataset ({dt.date.today():%Y-%m-%d})\n\n"
        f"{len(wide)} submissions from {len(people)} people "
        f"(people per split: train {counts['train']}, val {counts['val']}, test {counts['test']}; "
        "all of a person's submissions share one split).\n\n"
        "- `labels.csv`: one row per submission. Lengths in cm; `<landmark>__relaxed_cm` (tape just touching), "
        "`__snug_cm` (tape pulled snug), `__tape_height_cm` (floor to tape, standing). `clothing` = what was worn.\n"
        "- `labels_long.csv`: the same, one row per submission × landmark.\n"
        "- `people.csv`: submissions per person and date range.\n"
        "- `subjects/<person>/<submission>/`: photos, annotated guides, turn video, `capture.json` (phone tilt log, lens, pose keypoints).\n"
        "- `qc_report.csv`: missing files, implausible values, and advisory `sanity:` notes (changes larger than "
        "expected for the time between a person's submissions). Nothing was removed.\n\n"
        "No names, contact details or consent records are included.\n", encoding="utf-8")
    print(f"{len(wide)} submissions from {len(people)} people -> {out}  ({len(qc_rows)} QC notes; see qc_report.csv)")


if __name__ == "__main__":
    main()
