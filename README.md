# facegallery

Take a photo on your phone, upload it, and the server finds the faces in it.
Photos of the same person are grouped together, and you can browse them by person.

| Folder | What it is |
| --- | --- |
| `app/` | Flutter app for Android, iOS and the web. One codebase: capture and upload on the phone, browse the gallery anywhere. |
| `server/` | Python API (FastAPI). InsightFace finds faces and computes a face embedding; faces whose embeddings are similar enough are filed under the same person. |

## How grouping works

1. The photo is turned upright (EXIF rotation), shrunk to at most 2048 px and saved.
2. InsightFace (`buffalo_l`: SCRFD detector + ArcFace) finds each face and returns a 512-number embedding.
3. Each face is compared with every known person's average embedding (cosine similarity).
   If the best match is at least `FACE_MATCH_THRESHOLD` it joins that person, otherwise it becomes a new person.
   One person is used at most once per photo.
4. Metadata lives in SQLite; photos and face thumbnails are files under `DATA_DIR`.

## Run the server

```bash
cd server
pip install -r requirements-dev.txt
uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000
```

The face model (~280 MB) is downloaded to `~/.insightface` on the first upload.
API docs: http://localhost:8000/docs

| Variable | Default | Meaning |
| --- | --- | --- |
| `DATA_DIR` | `server/data` | Where the database, photos and thumbnails are stored |
| `FACE_MODEL` | `buffalo_l` | InsightFace model pack |
| `FACE_MATCH_THRESHOLD` | `0.5` | Similarity needed to count as the same person. Lower merges more, higher splits more |
| `FACE_MIN_SCORE` | `0.6` | Faces the detector is less sure about are ignored |
| `MAX_UPLOAD_MB` | `20` | Largest upload accepted |
| `MAX_IMAGE_SIDE` | `2048` | Photos are downscaled to this size |
| `CORS_ORIGINS` | `*` | Comma-separated origins allowed to call the API from a browser |

### API

| Method | Path | |
| --- | --- | --- |
| `POST` | `/photos` | Upload a photo (multipart field `file`); returns the faces and who they were filed under |
| `GET` | `/photos` | All photos, newest first (`limit`, `offset`) |
| `GET` | `/photos/{id}` · `/photos/{id}/image` | One photo, or its image |
| `DELETE` | `/photos/{id}` | Delete a photo; people left with no photos are removed |
| `GET` | `/persons` | Everyone found, most photographed first |
| `GET` | `/persons/{id}` | One person with all their photos |
| `PATCH` | `/persons/{id}` | Rename: `{"name": "Asha"}` |
| `GET` | `/faces/{id}/thumb` | Square face thumbnail |

### Tests

```bash
cd server
pytest                                         # fast, uses a fake face engine
RUN_MODEL_TESTS=1 pytest tests/test_model.py   # real InsightFace model
```

## Run the app

```bash
cd app
flutter pub get
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000   # your computer's LAN address
```

- Android emulator: use `http://10.0.2.2:8000`.
- Web gallery: `flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:8000`,
  or `flutter build web --dart-define=API_BASE_URL=https://your-server` and host `build/web`.
- The app allows plain `http` to reach a dev server (Android `usesCleartextTraffic`,
  iOS local networking). Use `https` for a real deployment.

Tests: `flutter analyze && flutter test`

### Phone app

- **Android:** download the APK from the repository's Releases page and open it on the
  phone (allow installing from your browser or file app when asked). Build it yourself with
  `flutter build apk --release`. Release builds are signed with the debug key until a
  release key is set up, which is fine for installing directly but not for the Play Store.
- **Server address:** on first start the app points at `http://localhost:8000`. Tap the
  server button on Add photo (or "Change server address" on any connection message),
  enter the address of the computer running the server, for example
  `http://192.168.1.10:8000`, and use Check connection. Start the server with
  `--host 0.0.0.0` so other devices on the network can reach it.
- **iOS:** needs a Mac with Xcode. Open `app/ios/Runner.xcworkspace`, choose your team
  under Signing & Capabilities, then `flutter run --release` on a connected iPhone, or
  `flutter build ipa` to distribute through TestFlight (needs an Apple Developer account).

### Look and feel

A calm grey-green palette ("eucalyptus") with one accent, heather, kept for faces only:
face outlines on photos, the selected face, and new people. Names and titles use
Literata, controls use Figtree. Both fonts are bundled in `app/assets/fonts` under the
SIL Open Font License (licence files alongside), so the app needs no font CDN.
Colours, type and shapes live in `app/lib/theme.dart`. Light and dark follow the device.

## Next steps

- Merge two people the model split, and move a wrongly filed face.
- Sign-in, so each user only sees their own photos.
- Store photos in object storage and embeddings in a vector database (e.g. Postgres with pgvector) once there are many photos.
