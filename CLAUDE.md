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
| `server/app/store.py` | SQLite store (tables: events, photos, persons, faces, sequences, settings, name_suggestions, devices, not_same). Schema migrations happen in code on startup |
| `server/app/faces.py` | InsightFace wrapper (`buffalo_l`: SCRFD + ArcFace, 512-d embeddings) |
| `server/app/grouping.py` | Match a face to a person by cosine similarity with each person's mean embedding (`FACE_MATCH_THRESHOLD`) |
| `server/app/auth.py` | Admin PIN (`X-Admin-Pin` header / admin cookie), lockout after 10 wrong PINs per device in 5 min |
| `server/app/config.py` | `Settings` from environment variables (`DATA_DIR`, `ADMIN_PIN`, `FACE_*`, `MAX_*`, `CORS_ORIGINS`) |
| `server/app/static/` | Plain HTML/CSS/JS, no build step: `gallery.*` (guest gallery + people screen + sharing), `live.*` (TV live screen and all themes), `admin.*` (web admin page). Fonts are bundled |
| `server/tests/` | pytest; `conftest.py` provides a fake face engine so tests are fast and offline |
| `app/` | Flutter app (Android, iOS, web). `lib/booth/` photo booth mode (camera, Bluetooth shutter, upload queue), `lib/screens/` gallery/people/settings, `lib/api.dart` HTTP client, `lib/theme.dart` colours and type |
| `deploy/proxmox/create-ct.sh` | Run on a Proxmox host: creates a Debian 13 CT and runs `install.sh` in it |
| `deploy/proxmox/install.sh` | Install or update the server as a systemd service on Debian/Ubuntu |
| `deploy/backup.py`, `deploy/proxmox/restore.sh`, `deploy/proxmox/diagnose.sh` | Move data between servers, and check a restored server |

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
- Many guests at once (tested with 400 simulated phones): `/photos`, `/persons` and `/event`
  answers are built once and reused until `store.version` changes (it goes up on every
  commit; `Answers` in `main.py`), and carry an ETag so an unchanged list is a 304. Every
  write must go through `store.db.commit()` for that to stay correct. Photos of a gallery
  open to everyone are `public` (`IMAGE_SHARE`) so Cloudflare can keep them (needs a cache
  rule, see README); with a PIN, an end date or a hidden photo they stay `private`.
  One process only: the countdown, PIN lockouts and these answers live in memory.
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
  Warm Wishes (animated Christmas), plus Elmeasure (company blue and green, green square frames, logo top left from `static/elmeasure-logo.svg`), twelve Elmeasure Christmas looks (`elx-*`: styles in `static/live-elx.css` on a shared `body.elx` base, art drawn in `live.js` `FX["elx-..."]`), Gold, Party, Bright, Plain; layouts (single, photo wall, mixed, Polaroid pile, side by side, filmstrip, person spotlight), photo size (normal, large, full screen),
  names, counter, countdown banner, QR to the gallery, kiosk keep-awake/fullscreen.
  Design for 1080p viewed across a room; test themes at 1920×1080.
  Rotation: whole event (`pool`, refetched every 60 s, latest 30 merged in each poll) dealt
  from a shuffled deck; every photo is fetched and decoded (`ready()`) before its frame shows.
  Background music: `carols.js` (Web Audio music box, tunes as note strings; also used by the
  admin "Listen here") or host files in `DATA_DIR/music` via `/admin/music`.
- **Admin `/admin`**: PIN sign-in (cookie; the PIN can be changed under Gallery access, kept in the `settings` table until `ADMIN_PIN` in the env file changes). Photos (approve/hide/star/delete, bulk, group by; selected photos can be sent to the live screen: "show next" or "only these", `POST /live/show`, kept in memory and read by the screen through `/live/pulse`),
  gallery access, live screen, events, people (rename/merge/delete/zip), merge faces, overview.
  Merge faces (`/admin/look-alikes`): cosine similarity of people's mean embeddings; pairs
  from half of `FACE_MATCH_THRESHOLD` up, minus the `not_same` table (carried over on merge).
  Themes can take turns (`live_theme_mode` `rotate`, `live_theme_set`, `live_theme_minutes`, `live_theme_order`):
  `theme_now()` in `main.py` works the current theme out from the clock, so `/live/config` gives every screen the
  same one; the live page dips to dark (`#veil`) when it changes.
  The settings pages (Gallery access, Live screen) are cards in a two-column `.settings` grid with a sticky
  Save bar; the theme cards are drawn by `admin.js` from the hidden `<select name="live_theme">`.
- Check UI changes in a real browser at a phone size (e.g. 390×844) and a laptop size
  (1440×900); Playwright works well for screenshots.

### App notes

- The app is for the photo team only (since 1.3.0): take/upload photos, booth, read-only
  People and Photos. No admin features of its own and no stored PIN (since 1.5.1 Settings → Admin opens
  the server's admin page, which asks for the PIN each time): a phone asks for access
  (`POST /team/requests`, name + WhatsApp number), the host approves it on the admin page
  (Team tab), and the phone sends its own key in `X-Device-Token`. The key and status are
  kept in shared preferences (`team_*`); `lib/team_session.dart` holds them.
- Server addresses are built in, no setting: `LAN_URL` (default `http://192.168.41.226`)
  first with a 2 s check, then `PUBLIC_URL`. `PUBLIC_URL` is not in the code (public
  repo): always build with `--dart-define=PUBLIC_URL=https://<public gallery address>`
  (the address set in Admin → Gallery access → public address).
- Booth mode: Bluetooth shutter remotes act as keyboards (volume up/down, Enter, Space,
  camera, play/pause); presses < 0.8 s apart count once; countdown off/3/5 s; photos are
  saved the way the phone is held (uses `sensors_plus`); failed uploads queue on the
  phone and retry.
- DSLR mode (1.4.0, `lib/dslr/`): polls the phone's gallery (`photo_manager`, every 2 s)
  for photos added after the page opened, skips non-JPEG/PNG/WebP (RAW), reads a
  ~2048 px JPEG copy and sends it through the booth's `UploadQueue`. A camera app
  (Wi-Fi auto transfer or USB tethering) puts the photos in the gallery. Needs
  `READ_MEDIA_IMAGES`; with "selected photos only" access new photos may be missed.
  Camera on the USB cable (1.4.2, `CameraLink.kt` + `lib/dslr/camera_link.dart`): each JPEG is copied to
  `Pictures/Face Gallery` on the phone, uploaded, then removed from the phone unless "Keep photos on this
  phone" is on (shared preference `dslr_keep_copies`, off by default). The camera's card is never touched.
  Photographer tools (1.5.0): `recent_uploads.dart` keeps the last 12 uploads for the "Last photos" strip
  (star / take off the gallery through `PATCH /photos/{id}` with the phone's key, own photos only);
  "Send photos from this phone" puts hand-picked photos in the same queue (`GalleryWatcher.addPicked`);
  `MainActivity` answers `health` (battery, free space; the alarm sounds under 300 MB or 15 %) and
  `background`, which runs `UploadService`, a foreground service with a wake lock and Wi-Fi lock, so the
  Dart side keeps uploading with the screen off. Swiping the app away stops everything.
  Admin (1.5.1, `lib/screens/admin_page.dart`): Settings → Admin shows the server's own `/admin` page in a
  web view (`webview_flutter`). The app keeps no PIN: the web view's cookies are cleared when the page
  opens, closes, and after 2 minutes out of sight, so the server's page asks for the PIN each time.
  File uploads (logo, music) and zip downloads don't work inside the web view; use a browser for those.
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
flutter build apk --release --dart-define=PUBLIC_URL=https://<public gallery address>
# → build/app/outputs/flutter-apk/app-release.apk
```

- **Signing:** `android/app/build.gradle.kts` signs release builds with the **debug key**
  (no release keystore yet). 1.2.0/1.2.1 were signed with a debug key that is lost, so
  1.3.0 uses a new one: the debug key of the Windows PC that builds it
  (`%USERPROFILE%\.android\debug.keystore`, made by the first Flutter build; standard
  debug credentials: store/key password `android`, alias `androiddebugkey`). Phones with
  1.2.x must uninstall the old app before installing 1.3.0. Keep a copy of that keystore
  somewhere safe (not in git): every later APK must be signed with it, or phones have to
  uninstall again. Check a build with `apksigner verify --print-certs app-release.apk`
  and compare the SHA-256 with the previous APK on the `downloads` branch.
  1.3.0 key SHA-256: `c5f16affae957c832f9598672bd2a092832bdea835393b75b5ca05640a178149`.
- **Office network:** the FortiGate inspects SSL, and Java doesn't trust its certificate,
  so Gradle can't download. Build with `$env:JAVA_TOOL_OPTIONS =
  '-Djavax.net.ssl.trustStoreType=Windows-ROOT'` (Java uses the Windows certificates).
  Release lint is off in `app/build.gradle.kts` (its detector crashes with AGP 9.3).
  The Gradle heap is 4 GB (`app/android/gradle.properties`), so a 16 GB laptop stays
  usable while building; run `.\gradlew --stop` in `app/android` afterwards to free it.
- **Versioning:** `version: X.Y.Z+N` in `app/pubspec.yaml`; `N` (versionCode) must
  increase every release. Published so far: 1.1.0, 1.2.0+3, 1.2.1+4, 1.3.0+5 (team phones, new key), 1.4.0+6 (DSLR mode), 1.4.1+7 (same code as 1.4.0, built for the temporary server on 192.168.4.94:8090 with `--dart-define=LAN_URL=http://192.168.4.94:8090` and that server's public address; the next release for the main server needs a higher version), 1.4.2+8 (camera on the USB cable), 1.4.3+9 (pause, alarm, send missed photos, phone's copy removed after upload), 1.4.4+10 (switch: keep photos on the phone or remove them after upload), 1.5.0+11 (photographer tools: last photos strip with star and take down, send photos from the phone, battery and space warning, uploads carry on with the screen off), 1.5.1+12 (Admin in Settings); 1.4.2 to 1.5.1 were also built for the temporary server. Keep `appVersion` in `app/lib/config.dart` in step.
- **Publishing:** commit the APK as `face-gallery-<version>.apk` to the `downloads`
  branch and update its README. Phone link:
  `https://github.com/gurunave/facegallery/raw/downloads/face-gallery-<version>.apk`.
  A QR of the link is handy for the booth phone.
- iOS needs a Mac with Xcode (not used so far).

## Production deployment

| | |
| --- | --- |
| Host | Proxmox host `pve` at **192.168.41.235** (SSH as root with a key), container **CT 103**, Debian 13 |
| Address | **http://192.168.41.226/** (port 80, `FG_PORT=80`) |
| Public | Cloudflare Tunnel (`cloudflared` service in the CT), public hostname → service HTTP `localhost:80` |
| Code | `/opt/facegallery` (git checkout + `.venv`) |
| Data | `/var/lib/facegallery` (`DATA_DIR`: DB, photos, thumbs, face model) |
| Settings | `/etc/facegallery/facegallery.env` (`ADMIN_PIN`, `FG_BRANCH`, `FG_PORT`) |
| Shell | CT 103 has no SSH key (password only): run commands from `pve` with `ssh root@192.168.41.235 'pct exec 103 -- <command>'` |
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

**Move data between servers:**

1. Old server: `python backup.py <DATA_DIR> facegallery-backup.tar.gz` (SQLite online
   backup, safe while running, refuses a folder with no photos), then
   `python -m http.server 8001` to serve it.
2. Proxmox host:
   `pct exec 103 -- bash -c "curl -fo /root/fg.tar.gz http://<old-ip>:8001/facegallery-backup.tar.gz && curl -fsSL https://raw.githubusercontent.com/gurunave/facegallery/main/deploy/proxmox/restore.sh | bash -s /root/fg.tar.gz"`
   (stops the service, keeps current data in `/var/lib/facegallery/previous-<date>`,
   unpacks, fixes ownership, restarts).
3. If photos don't show: run `deploy/proxmox/diagnose.sh` in the CT (read-only report:
   DB photo count vs files, ownership, a test image fetch, recent errors). Quick fix:
   `chown -R facegallery:facegallery /var/lib/facegallery && systemctl restart facegallery`.
   Clean up old restores with `rm -rf /var/lib/facegallery/previous-*` once happy.

**Backups:** there is no scheduled backup yet. `backup.py` can be run in the CT
(`python3 /opt/facegallery/deploy/backup.py /var/lib/facegallery -`) and piped off-box.

## Open work (as of 2026-12-11)

All PRs up to #16 are merged into `main`, and CT 103 runs the latest `main` (updated
2026-12-11: 63 photos, 49 people). The public gallery address is set in Admin to the
tunnel's https URL.

Pending:

- **Backups:** nothing backs up `/var/lib/facegallery` yet. Simplest option: a nightly
  Proxmox backup job for CT 103 on `pve`; or run `deploy/backup.py` on a schedule and
  copy the archive off the box.
- **App:** no new build is needed. The booth countdown call (`POST /live/countdown`,
  PR #10) is already in 1.2.1, and nothing under `app/` has changed since. If the live
  screen ever shows no "Smile!" banner while the booth counts down, the 1.2.1 APK was
  probably built before #10 was merged: then build `1.2.2+5` with the 1.2.1 key (above)
  and publish it to `downloads`.
- Ideas from README "Next steps": per-user sign-in; object storage and a vector DB
  (pgvector) once photo counts grow.
