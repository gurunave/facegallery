#!/usr/bin/env bash
# Restores a backup made with deploy/backup.py into this Facegallery server
# (a CT made by create-ct.sh, or any machine set up with install.sh).
#
#   bash restore.sh facegallery-backup-20261211-1200.tar.gz
#   ssh root@old-server 'python3 /opt/facegallery/deploy/backup.py /var/lib/facegallery -' | bash restore.sh -
#
# The server is stopped while restoring. The data that was here before is kept in
# /var/lib/facegallery/previous-<date> until you delete it.
set -euo pipefail

DATA_DIR=${DATA_DIR:-/var/lib/facegallery}
SVC_USER=${SVC_USER:-facegallery}
SRC=${1:-}

die() { printf '\033[1;31mError: %s\033[0m\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "run as root."
[[ -n $SRC ]] || die "usage: restore.sh <backup.tar.gz | ->"
[[ $SRC == - || -f $SRC ]] || die "$SRC not found."
[[ -d $DATA_DIR ]] || die "$DATA_DIR doesn't exist. Run install.sh first."

tmp=$(mktemp -d "$DATA_DIR/.restore-XXXX")
trap 'rm -rf "$tmp"' EXIT
echo "Unpacking the backup..."
if [[ $SRC == - ]]; then tar -xzf - -C "$tmp"; else tar -xzf "$SRC" -C "$tmp"; fi
[[ -f $tmp/facegallery-data/facegallery.db ]] || die "this file isn't a Facegallery backup (no facegallery-data/facegallery.db)."

echo "Stopping the server..."
systemctl stop facegallery 2>/dev/null || true

old="$DATA_DIR/previous-$(date +%Y%m%d-%H%M%S)"
mkdir "$old"
shopt -s dotglob nullglob
for f in "$DATA_DIR"/*; do
  name=$(basename "$f")
  case $name in .insightface|.restore-*|previous-*) continue ;; esac
  mv "$f" "$old/"
done
mv "$tmp"/facegallery-data/* "$DATA_DIR/"
chown -R "$SVC_USER:$SVC_USER" "$DATA_DIR"

echo "Starting the server..."
systemctl start facegallery 2>/dev/null || true
photos=$(find "$DATA_DIR/photos" -type f 2>/dev/null | wc -l)
echo "Restored $photos photo files. The old data is in $old (delete it when you're happy)."
