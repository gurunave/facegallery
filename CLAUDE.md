# CLAUDE.md

Guidance for Claude Code working in this repository. Facegallery is a photo booth with
face grouping: a phone on a tripod takes photos and uploads them, the server finds faces
and groups them by person, and guests browse "their" photos on their own phones.
README.md is the user-facing manual (features, API table, settings); this file is the
working notes for developing and maintaining it.

## Working rules

- Develop on a branch (`claude/<topic>` or `fix/<topic>`) and open a PR to `main`.
  Don't push to `main` directly. Squash-merge PRs.
- Keep README.md in step with behaviour changes (features, API table, settings table).
- Keep server start commands working on **both PowerShell (Windows) and bash**.
- After any change under `app/`, bump `version:` in `app/pubspec.yaml`, rebuild the APK
  and publish it on the `downloads` branch (see "Android app" below).
- Server-only changes (anything in `server/`, including `server/app/static/`) need no new
  app: users just update the server and refresh the browser.
- Run the tests before opening a PR: `cd server && pytest` and, for app changes,
  `cd app && flutter analyze && flutter test`.
- Never commit keystores, `.env` files, `server/data/`, or the admin PIN.
- Write user-facing text (UI strings, README) in plain, friendly English; the guests are
  party-goers, not engineers.

## Layout

| Path | What |
| --- | --- |
| `server/app/main.py` | FastAPI app factory `create_app()`: every route, Pydantic models, HTML pages (`/`, `/live`, `/admin`), QR codes, zips, OG tags |
| `server/app/store.py` | SQLite store (tables: events, photos, persons, faces, sequences, settings, name_suggestions). Schema migrations happen in code on startup |
| `server/app/faces.py` | InsightFace wrapper (`buffalo_l`: SCRFD + ArcFace, 512-d embeddings) |
| `server/app/grouping.py` | Match a face to a person by cosine similarity with each person's mean embedding (`FACE_MATCH_THRESHOLD`) |
| `server/app/auth.py` | Admin PIN (`X-Admin-Pin` header / admin cookie), lockout after 10 wrong PINs per device in 5 min |
| `server/app/config.py` | `Settings` from environment variables (`DATA_DIR`, `ADMIN_PIN`, `FACE_*`, `MAX_*`, `CORS_ORIGINS`) |
| `server/app/static/` | Plain HTML/CSS/JS, no build step: `gallery.*` (guest gallery + people screen + sharing), `live.*` (TV live screen and all themes), `admin.*` (web admin page). Fonts are bundled |
| `server/tests/` | pytest; `conftest.py` provides a fake face engine so tests are fast and offline |
| `app/` | Flutter app (Android, iOS, web). `lib/booth/` photo booth mode (camera, Bluetooth shutter, upload queue), `lib/screens/` gallery/people/settings, `lib/api.dart` HTTP client, `lib/theme.dart` colours and type |
| `deploy/proxmox/create-ct.sh` | Run on a Proxmox host: creates a Debian 13 CT and runs `install.sh` in it |
| `deploy/proxmox/install.sh` | Install or update the server as a systemd service on Debian/Ubuntu |
| `deploy/backup.py`, `deploy/proxmox/restore.sh`, `deploy/proxmox/diagnose.sh` | Move data between servers (on PR 15's branch until it merges) |

### Server notes

- `create_app(settings, engine)` takes an injectable face engine; tests pass a fake one.
  Real-model tests: `RUN_MODEL_TESTS=1 pytest tests/test_model.py` (downloads ~280 MB to
  `~/.insightface` the first time).
- Data lives in `DATA_DIR`: `facegallery.db` plus `photos/` and `thumbs/` folders. The DB
  stores file names, not absolute paths, so a data folder can be moved between machines.
- Photos are EXIF-rotated, downscaled to `MAX_IMAGE_SIDE` (2048) and saved; `/preview`
  serves a ≤720 px copy for grids.
- Every list is per event; the "current event" is what the gallery, live screen and new
  uploads use.
- Admin settings (gallery open/closed/PIN/expiry, downloads, approval mode, live screen
  on/off, PIN, speed, starred-only, theme, title, message, countdown) are rows in the
  `settings` table, edited from `/admin` via `GET/PUT /admin/settings`.
- The server runs behind Cloudflare Tunnel in production with `--proxy-headers
  --forwarded-allow-ips 127.0.0.1`, so the PIN lockout sees each guest's real address.
  Keep that working when touching auth.

### Web pages

- **Gallery `/`**: faces as filters (kept in the URL as `?person=3&person=7`), selfie
  search ("Find my photos", selfie compared, never stored), remember me, favourites,
  highlights (starred), zip download, WhatsApp/copy-link share (buttons always shown,
  because the native share sheet needs https), name search, sticky filter bar, guest name
  suggestions (host approves).
- **Live `/live`**: for a TV. New photos show first ("Just taken"), then cycles the latest
  ones. Themes: Attitude of Gratitude, Winter Wonderland, Silent Night, Merry & Bright,
  Warm Wishes (animated Christmas), plus Gold, Party, Bright, Plain; photo wall/mosaic,
  names, counter, countdown banner, QR to the gallery, kiosk keep-awake/fullscreen.
  Design for 1080p viewed across a room; test themes at 1920×1080.
- **Admin `/admin`**: PIN sign-in (cookie). Photos (approve/hide/star/delete, bulk),
  gallery access, live screen, events, people (rename/merge/delete/zip), overview.
- Check UI changes in a real browser at a phone size (e.g. 390×844) and a laptop size
  (1440×900); Playwright works well for screenshots.

### App notes

- Base URL is set in the app (Settings → Server address and PIN) and saved; the
  `--dart-define=API_BASE_URL=...` value is only the first-run default.
- Booth mode: Bluetooth shutter remotes act as keyboards (volume up/down, Enter, Space,
  camera, play/pause); presses < 0.8 s apart count once; countdown off/3/5 s; photos are
  saved the way the phone is held (uses `sensors_plus`); failed uploads queue on the
  phone and retry.
- The app allows cleartext http for LAN servers.

## Run locally (Windows, PowerShell)

Prereqs: `winget install Git.Git Python.Python.3.12` (and Flutter + Android Studio for
the app).

```powershell
cd server
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
$env:ADMIN_PIN = "1234"     # optional
.\.venv\Scripts\python.exe -m uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000 --reload
.\.venv\Scripts\python.exe -m pytest
```

bash equivalent:

```bash
cd server && python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
ADMIN_PIN=1234 uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000 --reload
pytest
```

Then: gallery http://localhost:8000/, live http://localhost:8000/live, admin
http://localhost:8000/admin, API docs http://localhost:8000/docs. Local data goes to
`server/data/` (git-ignored). Note: the very first "PowerShell one-liner" users were
given clones to `$HOME\facegallery`, so a user's live data on Windows may be in
`$HOME\facegallery\server\data`, not in this checkout.

## Android app: build, sign, publish

```bash
cd app
flutter pub get
flutter analyze && flutter test
flutter build apk --release     # build/app/outputs/flutter-apk/app-release.apk
```

- **Signing:** `android/app/build.gradle.kts` signs release builds with the **debug key**
  (no release keystore yet). Installed phones have 1.2.0/1.2.1 signed with one specific
  debug key, so every new APK must be signed with the same key or it won't install over
  the old app (users would have to uninstall and lose settings).
  The key is `debug.keystore` (standard debug credentials: store/key password `android`,
  alias `androiddebugkey`). A copy is in the Claude project files
  (`android-signing/debug.keystore`). Put it at `%USERPROFILE%\.android\debug.keystore`
  (Windows) or `~/.android/debug.keystore` before building. Never commit it.
  Check a build with `apksigner verify --print-certs app-release.apk` and compare the
  SHA-256 with the 1.2.1 APK on the `downloads` branch.
- **Versioning:** `version: X.Y.Z+N` in `app/pubspec.yaml`; `N` (versionCode) must
  increase every release. Published so far: 1.1.0, 1.2.0+3, 1.2.1+4.
- **Publishing:** commit the APK as `face-gallery-<version>.apk` to the `downloads`
  branch and update its README. Phone link:
  `https://github.com/gurunave/facegallery/raw/downloads/face-gallery-<version>.apk`.
  A QR of the link is handy for the booth phone.
- iOS needs a Mac with Xcode (not used so far).

## Production deployment

| | |
| --- | --- |
| Host | Proxmox, container **CT 103**, Debian 13 |
| Address | **http://192.168.41.226/** (port 80, `FG_PORT=80`) |
| Public | Cloudflare Tunnel (`cloudflared` service in the CT), public hostname → service HTTP `localhost:80` |
| Code | `/opt/facegallery` (git checkout + `.venv`) |
| Data | `/var/lib/facegallery` (`DATA_DIR`: DB, photos, thumbs, face model) |
| Settings | `/etc/facegallery/facegallery.env` (`ADMIN_PIN`, `FG_BRANCH`, `FG_PORT`) |
| Service | `systemctl status facegallery`, `journalctl -u facegallery -f` (runs as user `facegallery`) |
| Old server | 192.168.40.234 (Windows PC), data migrated to CT 103 on 2026-12-11 |

**Update the server** to the latest `main` (photos and settings are kept), from the
Proxmox host shell:

```bash
pct exec 103 -- env FG_BRANCH=main bash /opt/facegallery/deploy/proxmox/install.sh
```

`FG_BRANCH`, `FG_PORT` and `ADMIN_PIN` are remembered in the env file, so after the first
time `pct exec 103 -- bash /opt/facegallery/deploy/proxmox/install.sh` is enough. To try
an unmerged branch on the server, pass `FG_BRANCH=<branch>` and switch back to `main`
afterwards. Change the PIN with `env ADMIN_PIN=new-pin`.

New CT from scratch (Proxmox host shell):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/gurunave/facegallery/main/deploy/proxmox/create-ct.sh)"
```

(settings like `CT_CORES`, `CT_RAM`, `CT_IP`, `FG_PORT`, `CF_TUNNEL_TOKEN` go in front;
see the top of the script).

**Move data between servers** (scripts on PR 15's branch `claude/project-thread-10pl7v`
until it merges; afterwards use `main` in the URLs):

1. Old server: `python backup.py <DATA_DIR> facegallery-backup.tar.gz` (SQLite online
   backup, safe while running, refuses a folder with no photos), then
   `python -m http.server 8001` to serve it.
2. Proxmox host:
   `pct exec 103 -- bash -c "curl -fo /root/fg.tar.gz http://<old-ip>:8001/facegallery-backup.tar.gz && curl -fsSL https://raw.githubusercontent.com/gurunave/facegallery/<branch>/deploy/proxmox/restore.sh | bash -s /root/fg.tar.gz"`
   (stops the service, keeps current data in `/var/lib/facegallery/previous-<date>`,
   unpacks, fixes ownership, restarts).
3. If photos don't show: run `deploy/proxmox/diagnose.sh` in the CT (read-only report:
   DB photo count vs files, ownership, a test image fetch, recent errors). Quick fix:
   `chown -R facegallery:facegallery /var/lib/facegallery && systemctl restart facegallery`.
   Clean up old restores with `rm -rf /var/lib/facegallery/previous-*` once happy.

**Backups:** there is no scheduled backup yet. `backup.py` can be run in the CT
(`python3 /opt/facegallery/deploy/backup.py /var/lib/facegallery -`) and piped off-box.

## Open work (as of 2026-12-11)

| PR | Branch | State | Notes |
| --- | --- | --- | --- |
| #8 App version 1.2.1 | `claude/project-thread-ahi3ma` | open | Bumps `pubspec.yaml` to `1.2.1+4` to match the published APK. Merge it (or fold into the next bump) |
| #13 Gallery: photo links, public address, send my photos, name a friend, QR, alerts, slideshow | `claude/project-thread-hm7wk3` | open, mergeable | Server/static only. Adds `public_url` admin setting (set it to the Cloudflare Tunnel https address), OG tags for `/?photo=ID`, QR with `person=`. Tests in `tests/test_sharing.py` |
| #15 Backup and restore scripts | `claude/project-thread-10pl7v` | open | `deploy/backup.py`, `restore.sh`, `diagnose.sh`. Used successfully for the 192.168.40.234 → CT 103 move; merge it |

Pending:

- **App 1.2.2** is not built yet. It's needed for the live-screen "Smile!" countdown
  banner (the booth app tells the server when it starts a countdown, from PR 10) and
  anything else changed in `app/` since 1.2.1. Build with the 1.2.1 key (above), bump to
  `1.2.2+5`, publish to `downloads`.
- After #13 merges and the server is updated, set Admin → Gallery access → Public gallery
  address to the tunnel's https URL so WhatsApp links and QR codes work off the Wi‑Fi.
- Ideas from README "Next steps": per-user sign-in; object storage and a vector DB
  (pgvector) once photo counts grow; scheduled backups of `/var/lib/facegallery`.
