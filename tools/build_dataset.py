#!/usr/bin/env python3
"""Build a labelled dataset directory from Allele Collect submissions.

Inputs: any mix of
  - the Drive folder  "Allele Collect/dataset/subjects"  (synced or downloaded),
  - exported participant folders, or
  - participant .zip files shared from the app.
Every folder that contains a meta.json is treated as one participant.

Output (default ./allele_dataset_<date>):
  labels.csv        one row per participant: body info + every landmark's
                    tape_height / relaxed / snug (cm)
  labels_long.csv   one row per participant x landmark
  splits.csv        person-level train/val/test split (stable: hash of the ID)
  qc_report.csv     problems found (missing files, implausible numbers)
  subjects/<PID>/   images, video and per-participant label files (copied)
  frames/<PID>/     optional: N frames extracted from turn.mp4 (--frames N)
  README.md         schema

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
from pathlib import Path

DATA_FILES = ["meta.json", "measurements.csv", "capture.json", "front.jpg", "side.jpg",
              "front_annotated.jpg", "side_annotated.jpg", "turn.mp4"]
REQUIRED = ["meta.json", "measurements.csv", "front.jpg", "side.jpg", "turn.mp4"]
BODY_COLS = ["height_cm", "weight_kg", "sex", "stickers_used", "dataset_trust_member", "app_version", "exported_at"]


def _unzip(path, scratch):
    dest = scratch / f"{path.stem}_{hashlib.sha1(str(path).encode()).hexdigest()[:8]}"
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():  # refuse path traversal
            if n.startswith(("/", "\\")) or ".." in Path(n).parts:
                raise SystemExit(f"unsafe path in {path}: {n}")
        z.extractall(dest)
    return dest


def find_subjects(inputs, scratch):
    """Returns [(pid, folder, meta)] for every participant found (zips are
    unpacked into scratch). If a participant appears twice, the latest export wins."""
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
        pid = meta.get("participant_id") or folder.name
        if pid in seen and str(meta.get("exported_at", "")) <= str(seen[pid][1].get("exported_at", "")):
            continue
        seen[pid] = (folder, meta)
    return [(pid, folder, meta) for pid, (folder, meta) in sorted(seen.items())]


def split_of(pid, val=0.1, test=0.1):
    h = int(hashlib.sha1(pid.encode()).hexdigest()[:8], 16) / 0xFFFFFFFF
    return "test" if h < test else ("val" if h < test + val else "train")


def num(v):
    try:
        return None if v in (None, "") else float(v)
    except (TypeError, ValueError):
        return None


def qc(pid, folder, meta, rows):
    issues = []
    for f in REQUIRED:
        if not (folder / f).exists():
            issues.append(f"missing {f}")
    h = num(meta.get("height_cm"))
    if h is None:
        issues.append("no body height")
    elif not 120 <= h <= 220:
        issues.append(f"body height {h} cm implausible")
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
        subjects = list(find_subjects(args.inputs, Path(tmp)))
        if not subjects:
            raise SystemExit("no participants found (looked for meta.json)")
        landmarks = []
        wide, long_rows, splits, qc_rows = [], [], [], []
        for pid, folder, meta in subjects:
            rows = meta.get("rows") or []
            for r in rows:
                if r.get("id") and r["id"] not in landmarks:
                    landmarks.append(r["id"])
            dest = out / "subjects" / pid
            dest.mkdir(parents=True, exist_ok=True)
            for f in DATA_FILES:
                if f == "turn.mp4" and args.no_video:
                    continue
                if (folder / f).exists():
                    shutil.copy2(folder / f, dest / f)
            if args.frames and (folder / "turn.mp4").exists():
                extract_frames(folder / "turn.mp4", out / "frames" / pid, args.frames)
            rec = {"participant_id": pid, **{c: meta.get(c) for c in BODY_COLS}}
            for r in rows:
                for k in ("tape_height_cm", "relaxed_cm", "snug_cm"):
                    rec[f"{r['id']}__{k}"] = r.get(k)
                long_rows.append({"participant_id": pid, "landmark": r.get("id"), "label": r.get("label"),
                                  "tape_height_cm": r.get("tape_height_cm"), "relaxed_cm": r.get("relaxed_cm"),
                                  "snug_cm": r.get("snug_cm"), "note": r.get("note", "")})
            wide.append(rec)
            splits.append({"participant_id": pid, "split": split_of(pid)})
            for issue in qc(pid, folder, meta, rows):
                qc_rows.append({"participant_id": pid, "issue": issue})

    cols = ["participant_id", *BODY_COLS] + [f"{l}__{k}" for l in landmarks for k in ("tape_height_cm", "relaxed_cm", "snug_cm")]

    def write(name, fields, data):
        with open(out / name, "w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=fields, extrasaction="ignore")
            w.writeheader()
            w.writerows(data)

    write("labels.csv", cols, wide)
    write("labels_long.csv", ["participant_id", "landmark", "label", "tape_height_cm", "relaxed_cm", "snug_cm", "note"], long_rows)
    write("splits.csv", ["participant_id", "split"], splits)
    write("qc_report.csv", ["participant_id", "issue"], qc_rows)
    counts = {s: sum(1 for x in splits if x["split"] == s) for s in ("train", "val", "test")}
    (out / "README.md").write_text(
        f"# Allele body dataset ({dt.date.today():%Y-%m-%d})\n\n"
        f"{len(wide)} participants (train {counts['train']}, val {counts['val']}, test {counts['test']}; split by person).\n\n"
        "- `labels.csv`: one row per participant. Lengths in cm; `<landmark>__relaxed_cm` (tape just touching), "
        "`__snug_cm` (tape pulled snug), `__tape_height_cm` (floor to tape, standing).\n"
        "- `labels_long.csv`: the same, one row per participant × landmark.\n"
        "- `subjects/<id>/`: front/side photos, annotated guides, turn video, `capture.json` (phone tilt log, lens, pose keypoints).\n"
        "- `qc_report.csv`: issues to review before training.\n\n"
        "No names, contact details or consent records are included.\n", encoding="utf-8")
    print(f"{len(wide)} participants -> {out}  ({len(qc_rows)} QC issues; see qc_report.csv)")


if __name__ == "__main__":
    main()
