# facegallery

Take a photo on your phone, upload it, and the server finds the faces in it.
Photos of the same person are grouped together, and you can browse them by person.

Made for a photo booth: a phone on a tripod takes a photo each time someone presses a
Bluetooth shutter remote and uploads it by itself. Guests open the gallery on their own
phones (a QR code on the booth screen links to it) and tap faces to find their photos.

| Folder | What it is |
| --- | --- |
| `app/` | Flutter app for Android, iOS and the web. One codebase: capture and upload on the phone, browse the gallery anywhere. |
| `server/` | Python API (FastAPI). InsightFace finds faces and computes a face embedding; faces whose embeddings are similar enough are filed under the same person. Also serves the guest gallery page at `/`. |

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
Gallery for guests: http://localhost:8000/ (from other devices, use the computer's LAN
address, for example `http://192.168.1.10:8000/`). API docs: http://localhost:8000/docs

### Guest gallery

A plain HTML page served by the server, so it loads quickly on any phone with no app
to install. Faces along the top are filters: tap one face to see that person's photos,
or several to see photos they're in together. The filter is kept in the address
(`/?person=3&person=7`), so a filtered view can be shared. New photos appear on their
own every few seconds. Tap a photo to view it full size, swipe or use the arrow keys to
move between photos, and Save photo to download it. Its files are in `server/app/static`.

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
| `GET` | `/` | The guest gallery page |
| `GET` | `/photos` | Photos, newest first (`limit`, `offset`). Repeat `person=` to get only photos with all those people. The total is in the `X-Total-Count` header |
| `GET` | `/photos/{id}` · `/photos/{id}/image` | One photo, or its image (`?download=true` to save it as a file) |
| `GET` | `/photos/{id}/preview` | A copy at most 720 px, for grids |
| `DELETE` | `/photos/{id}` | Delete a photo; people left with no photos are removed |
| `GET` | `/persons` | Everyone found, most photographed first |
| `GET` | `/persons/{id}` | One person with all their photos |
| `PATCH` | `/persons/{id}` | Rename: `{"name": "Asha"}` |
| `DELETE` | `/persons/{id}` | Delete a person and every photo they are in, group photos included |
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

- **Android:** download the APK from the `downloads` branch and open it on the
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

### Photo booth

1. Start the server, and put the phone and the server on the same Wi-Fi.
2. In the app, set the server address (server button on Add photo).
3. Pair the Bluetooth shutter remote with the phone in the phone's Bluetooth settings.
4. On Add photo, open **Photo booth**. The screen shows the live camera and stays on.
5. Each press of the remote takes a photo. It uploads in the background while the booth
   keeps shooting; the pill at the bottom shows what's uploading. If the server can't be
   reached, photos wait on the phone and upload when it's back.
6. Guests scan the QR code on screen to open the gallery. The QR button hides it.

Notes:
- Remotes act as a keyboard. Volume up (the usual one), volume down, Enter, Space, the
  camera key and play/pause all take a photo, and the volume doesn't change while the
  booth is open. Presses less than 0.8 s apart count as one.
- The back camera is used by default (better photos). The switch button changes to the
  front camera, so people can see themselves, and the choice is remembered.
- Leaving the booth asks first, and warns if photos are still uploading.
- Remotes work on Android. iPhones keep volume buttons to themselves, so on iOS only
  remotes that send Enter or Space work; use the on-screen button otherwise.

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
