#!/usr/bin/env bash
# Prints what's needed to find out why photos don't show. Run inside the CT as root:
#   pct exec <CTID> -- bash /opt/facegallery/deploy/proxmox/diagnose.sh
DATA_DIR=${DATA_DIR:-/var/lib/facegallery}
PORT=$(sed -n 's/^FG_PORT=//p' /etc/facegallery/facegallery.env 2>/dev/null); PORT=${PORT:-8000}

echo "== Data folder"; ls -la "$DATA_DIR"
echo; echo "== Files: $(find "$DATA_DIR/photos" -type f 2>/dev/null | wc -l) photos, $(find "$DATA_DIR/thumbs" -type f 2>/dev/null | wc -l) thumbnails"
echo "Owners in photos/: $(stat -c '%U:%G %a' "$DATA_DIR"/photos/* 2>/dev/null | sort | uniq -c | tr '\n' ';')"
echo; echo "== Database"
/opt/facegallery/.venv/bin/python - "$DATA_DIR" <<'PY'
import sqlite3, sys
from pathlib import Path
d = Path(sys.argv[1]); db = sqlite3.connect(f"file:{d/'facegallery.db'}?mode=ro", uri=True)
rows = db.execute("SELECT id, filename, event_id, hidden FROM photos ORDER BY id").fetchall()
missing = [r for r in rows if not (d / "photos" / r[1]).is_file()]
print(f"{len(rows)} photos in the database, {len(missing)} of them have no file")
for r in missing[:5]: print("  missing:", r)
if rows: print("example filename:", repr(rows[-1][1]))
print("photos per event:", db.execute("SELECT event_id, COUNT(*) FROM photos GROUP BY event_id").fetchall())
print("events:", db.execute("SELECT id, name FROM events").fetchall())
for k, v in db.execute("SELECT key, value FROM settings WHERE key != 'secret'"): print(f"setting {k} = {v[:120]}")
PY
echo; echo "== Server answers"
curl -s -o /dev/null -w "/health %{http_code}\n" "http://127.0.0.1:$PORT/health"
curl -s "http://127.0.0.1:$PORT/photos?limit=1" | head -c 400; echo
id=$(curl -s "http://127.0.0.1:$PORT/photos?limit=1" | grep -o '"id":[0-9]*' | head -1 | cut -d: -f2)
[[ -n $id ]] && for p in image preview; do curl -s -o /dev/null -w "/photos/$id/$p %{http_code}\n" "http://127.0.0.1:$PORT/photos/$id/$p"; done
echo; echo "== Recent server log"; journalctl -u facegallery -n 25 --no-pager 2>/dev/null | grep -v '" 200' | tail -25
