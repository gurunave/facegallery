#!/usr/bin/env python3
"""Packs all Facegallery data (photos, faces, people, events, admin settings) into one file.

Works on Windows, macOS and Linux with plain Python 3 (no extra packages), and is safe to run
while the server is running: the database is copied with SQLite's online backup.

    python backup.py                          # finds the data folder, writes facegallery-backup-<date>.tar.gz
    python backup.py C:\\facegallery\\server\\data my-backup.tar.gz
    python3 backup.py /var/lib/facegallery -   # write to stdout, to pipe over ssh

The face model (.insightface) is left out; the new server downloads it again.
Restore on the new server with deploy/proxmox/restore.sh.
"""
import os
import sqlite3
import sys
import tarfile
import tempfile
from datetime import datetime
from pathlib import Path

DB = "facegallery.db"
SKIP = {DB, DB + "-wal", DB + "-shm"}


def find_data_dir() -> Path:
    here = Path(__file__).resolve().parent
    for p in [os.getenv("DATA_DIR"), "/var/lib/facegallery", here.parent / "server" / "data", Path.cwd() / "data",
              Path.cwd() / "server" / "data"]:
        if p and (Path(p) / DB).is_file():
            return Path(p)
    sys.exit("Couldn't find the data folder (with facegallery.db). Give it as the first argument.")


def main() -> None:
    args = [a for a in sys.argv[1:] if a != "--allow-empty"]
    data_dir = Path(args[0]) if args else find_data_dir()
    if not (data_dir / DB).is_file():
        sys.exit(f"No {DB} in {data_dir}")
    out = args[1] if len(args) > 1 else f"facegallery-backup-{datetime.now():%Y%m%d-%H%M}.tar.gz"
    log = sys.stderr

    with tempfile.TemporaryDirectory() as tmp:
        snapshot = Path(tmp) / DB
        src = sqlite3.connect(f"file:{data_dir / DB}?mode=ro", uri=True, timeout=30)
        dst = sqlite3.connect(snapshot)
        src.backup(dst)
        photos = dst.execute("SELECT COUNT(*) FROM photos").fetchone()[0]
        if photos == 0 and "--allow-empty" not in sys.argv:
            sys.exit(f"{data_dir} has no photos in its database, so it's probably not the folder the server uses.\n"
                     "Look for the facegallery.db that sits next to a full photos folder (or add --allow-empty).")
        dst.close()
        src.close()

        fileobj = sys.stdout.buffer if out == "-" else open(out, "wb")
        count = 0
        with tarfile.open(fileobj=fileobj, mode="w|gz") as tar:
            tar.add(snapshot, arcname=f"facegallery-data/{DB}")
            for root, dirs, files in os.walk(data_dir):
                dirs[:] = sorted(d for d in dirs if not d.startswith(".") and not d.startswith("previous-"))  # skip .insightface (model) etc.
                rel_root = Path(root).relative_to(data_dir)
                for name in sorted(files):
                    if rel_root == Path(".") and (name in SKIP or name.startswith(".") or name.endswith(".py")):
                        continue
                    path = Path(root) / name
                    tar.add(path, arcname=(Path("facegallery-data") / rel_root / name).as_posix(), recursive=False)
                    count += 1
                    if count % 500 == 0:
                        print(f"  {count} files...", file=log)
        if out != "-":
            fileobj.close()
    where = "stdout" if out == "-" else f"{out} ({Path(out).stat().st_size / 1e6:.1f} MB)"
    print(f"Backed up {photos} photos (database and {count} files) from {data_dir} to {where}", file=log)


if __name__ == "__main__":
    main()
