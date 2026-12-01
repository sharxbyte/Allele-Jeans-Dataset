#!/usr/bin/env python3
"""Packs everything a Mac owner needs to build Allele Collect for an iPhone
into one zip: the app source, the Xcode project, the installer script and the
instructions.

  python tools/make_mac_bundle.py -o "Allele Collect for iPhone.zip" [--upload-settings allele_upload.json]

--upload-settings adds the upload address/key (from allele_upload.json, which
is never committed to the repository).
--public builds the kit for the public release (allele-collect-iphone-kit.zip):
same as the direct zip but without the remote-installation guide and scripts.
"""
import argparse
import subprocess
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOP = "Allele Collect for iPhone"
INCLUDE_PREFIXES = ("lib/", "ios/", "assets/")
INCLUDE_FILES = ("pubspec.yaml", "pubspec.lock", "analysis_options.yaml", "LICENSE", ".metadata")
EXCLUDE_PREFIXES = ("ios/ci/",)
EXTRA = {
    "mac/Install Allele Collect.command": "Install Allele Collect.command",
    "iPhone-sideload-instructions.txt": "READ ME FIRST - iPhone instructions.txt",
    "remote installation using someone elses mac to compile it.txt": "remote installation using someone elses mac to compile it.txt",
    # Remote installation helpers: Mac owner's scripts, and the iPhone owner's
    # Windows scripts (to forward; they can also run them straight from GitHub).
    "mac/connect-remote-iphone-virtualhere.command": "remote install scripts/Mac owner/connect-remote-iphone-virtualhere.command",
    "mac/install-usbfluxd.command": "remote install scripts/Mac owner/install-usbfluxd.command",
    "mac/connect-remote-iphone-usbfluxd.command": "remote install scripts/Mac owner/connect-remote-iphone-usbfluxd.command",
    "iPhone owner - remote install steps.txt": "remote install scripts/iPhone owner (Windows)/iPhone owner - remote install steps.txt",
    "windows/share-iphone-virtualhere.ps1": "remote install scripts/iPhone owner (Windows)/share-iphone-virtualhere.ps1",
    "windows/share-iphone-usbfluxd.ps1": "remote install scripts/iPhone owner (Windows)/share-iphone-usbfluxd.ps1",
    "windows/stop-sharing-iphone.ps1": "remote install scripts/iPhone owner (Windows)/stop-sharing-iphone.ps1",
}


def tracked_files():
    out = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    return [l for l in out.splitlines() if l]


def add(z, src: Path, arc: str, executable=False):
    info = zipfile.ZipInfo(f"{TOP}/{arc}")
    info.compress_type = zipfile.ZIP_DEFLATED
    mode = 0o755 if executable else 0o644
    info.external_attr = (0o100000 | mode) << 16  # regular file + unix permissions
    info.create_system = 3  # unix, so macOS honours the permissions
    z.writestr(info, src.read_bytes())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--out", default=f"{TOP}.zip")
    ap.add_argument("--public", action="store_true", help="public kit: leave out remote-installation material")
    ap.add_argument("--upload-settings", help="allele_upload.json to include (private zips only)")
    args = ap.parse_args()
    extra = {k: v for k, v in EXTRA.items() if not (args.public and "remote" in v)}

    files = [f for f in tracked_files()
             if (f.startswith(INCLUDE_PREFIXES) or f in INCLUDE_FILES) and not f.startswith(EXCLUDE_PREFIXES)]
    with zipfile.ZipFile(args.out, "w") as z:
        for f in files:
            add(z, ROOT / f, f)
        for src, arc in extra.items():
            p = ROOT / src
            if not p.exists():
                raise SystemExit(f"missing {src}")
            add(z, p, arc, executable=arc.endswith(".command"))
        if args.upload_settings:
            add(z, Path(args.upload_settings), "allele_upload.json")
    print(f"{args.out}: {len(files) + len(extra) + (1 if args.upload_settings else 0)} files"
          f"{' (includes upload settings)' if args.upload_settings else ''}")


if __name__ == "__main__":
    main()
