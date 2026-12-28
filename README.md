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

### Run it on Proxmox

`deploy/proxmox/create-ct.sh` makes a Debian 13 container (CT) on a Proxmox host and
runs the server in it as a service that starts with the CT. In the Proxmox web UI open
your node's **Shell** and run:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/gurunave/facegallery/main/deploy/proxmox/create-ct.sh)"
```

It asks for the admin PIN and, optionally, a Cloudflare Tunnel token (the long text after
`cloudflared service install` on the tunnel's setup page; pasting that whole command works
too). Then it creates the CT, installs everything, downloads the face model and prints the
gallery address, the PIN and the CT's root password. It takes 5 to 10 minutes.

With a tunnel token, point the tunnel's public hostname at service `HTTP`, URL
`localhost:8000`. The server runs with `--proxy-headers`, so the PIN lockout sees each
guest's own address rather than the tunnel's.

The CT gets 4 cores, 4 GB RAM and a 32 GB disk on `local-lvm` (or the first storage that
holds containers) with DHCP on `vmbr0`. Change any of it by putting settings in front of
the command, for example
`CT_CORES=6 CT_RAM=8192 CT_DISK=64 CT_IP=192.168.1.50/24 CT_GW=192.168.1.1 bash -c "$(curl ...)"`.
It uses a Debian 13 template if one is downloaded, otherwise Ubuntu 24.04 or Debian 12
(downloading it if needed); pick one yourself with `CT_TEMPLATE=<file name>`.
All settings are listed at the top of the script.

| Inside the CT | |
| --- | --- |
| `/opt/facegallery` | The code and its Python environment |
| `/var/lib/facegallery` | Photos, database and face model (`DATA_DIR`) |
| `/etc/facegallery/facegallery.env` | `ADMIN_PIN` and other settings |
| `systemctl status facegallery`, `journalctl -u facegallery -f` | Service status and logs |

To update to the latest code (photos and settings are kept), run on the Proxmox host
`pct exec <CTID> -- bash /opt/facegallery/deploy/proxmox/install.sh`. To change the PIN, add
`env ADMIN_PIN=new-pin` before `bash`. `deploy/proxmox/install.sh` also works on its own on
any Ubuntu 24.04 or Debian 12+ machine or VM.

### Move the data to another server

All data (photos, faces, people, events and admin-page settings) is in `DATA_DIR`.
`deploy/backup.py` packs it into one file; it needs only Python 3, works on Windows too,
and can run while the server is running. `deploy/proxmox/restore.sh` puts it on the new
server, stopping the server while it does and keeping the old data in
`/var/lib/facegallery/previous-<date>`. The face model and `ADMIN_PIN` aren't in the backup.

From a Windows or other PC to the Proxmox CT:

```bash
python deploy\backup.py server\data facegallery-backup.tar.gz      # on the old PC
scp facegallery-backup.tar.gz root@<proxmox-host>:/root/             # copy to the Proxmox host
pct push <CTID> /root/facegallery-backup.tar.gz /root/facegallery-backup.tar.gz   # on the Proxmox host
pct exec <CTID> -- bash /opt/facegallery/deploy/proxmox/restore.sh /root/facegallery-backup.tar.gz
```

From one Linux server or CT straight to another, over SSH (run on the new one):

```bash
ssh root@<old-server> 'python3 /opt/facegallery/deploy/backup.py /var/lib/facegallery -' | bash /opt/facegallery/deploy/proxmox/restore.sh -
```

### Guest gallery

A plain HTML page served by the server, so it loads quickly on any phone with no app
to install. Faces along the top are filters: tap one face to see that person's photos,
or several to see photos they're in together. The filter is kept in the address
(`/?person=3&person=7`), so a filtered view can be shared. New photos appear on their
own every few seconds. Tap a photo to view it full size, swipe or use the arrow keys to
move between photos, and Save photo to download it. Its files are in `server/app/static`.

- **Find my photos:** guests take a selfie; the server finds who they are and the gallery
  shows their photos. The selfie is only compared, never saved.
- **Download all:** with faces chosen, downloads all those photos as one zip file.
- **Share:** in the photo viewer, shares the photo to WhatsApp and other apps. Browsers
  only allow this on `https` pages, so on a plain `http` booth network only Save shows.
- The page title is the current event's name.

### Live screen

Open `http://<server>:8000/live` on a TV or laptop beside the booth. Each new photo shows
as soon as it arrives, marked "Just taken"; in between it shows photos from the whole event
(or every starred one) in a shuffled order, each once before any repeats, so early photos come
back too. With **Show only starred photos** on, a photo just taken still shows first, then the
screen goes back to the starred ones. Each photo is loaded before it appears, so frames are never empty. A QR code in the
corner opens the gallery. Hidden photos never appear.

Pick how photos are shown under Admin → Live screen → Layout:

- **Mixed** (default): one photo at a time, with a photo wall now and then
- **One photo at a time**, or a **Photo wall** of six that keeps changing
- **Polaroid pile**: each photo drops onto a pile as a white-framed print, with the names written underneath
- **Side by side**: two photos at a time, so upright phone photos fill a wide TV
- **Filmstrip**: one big photo with the latest ones sliding along underneath
- **Person spotlight**: one photo at a time, and now and then one named person with their face, name and a few of their photos

**Photo size** (same place) makes the photos bigger: **Normal** keeps the title above and the
footer below; **Large** shrinks the title and footer; **Full screen** drops the title, lets a
single photo fill the screen and lays the names and QR code over the bottom of it.

**Background music** (same place) plays through the screen's speakers:

- **Christmas carols**: Jingle Bells, Deck the Halls, We Wish You a Merry Christmas and
  Silent Night, played as a soft music box with chords (and sleigh bells). They're made in
  the browser, so there are no files and nothing to license. Tick the ones you want (none
  ticked plays them all) and use **Listen here** to hear them on the admin page.
- **Your own music files**: upload MP3, M4A, OGG, WAV or FLAC files (up to 40 MB each,
  `MAX_MUSIC_MB`); they play in a shuffled order. They're kept in `DATA_DIR/music`. Use music
  you're allowed to play at the event.
- **Volume** from 0 to 100%. Changes reach the screen within a few seconds.

The song's name shows in the top corner for a few seconds. Browsers only play sound after
someone clicks or presses a key on the page, so when the screen's browser blocks it, the screen
says "Click or press a key to start the music": one click is enough. For a kiosk that starts
by itself, start Chrome or Edge with `--autoplay-policy=no-user-gesture-required`.

### Admin PIN

Start the server with `ADMIN_PIN` set (any text; longer is safer) and uploading, deleting,
renaming, hiding, merging and managing events all need it. Viewing (the gallery, live
screen, selfie search and downloads) stays open to guests. Ten different wrong PINs from one device
within five minutes lock that device out for five minutes (an old PIN saved on a phone counts once, so it
only gets "wrong PIN" answers). The phone app never uses the PIN: team phones get their
own key when the host approves them (see Team phones). Without `ADMIN_PIN`, anyone on the network can make
changes, so set one before guests join the network.

```bash
ADMIN_PIN=choose-something uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000
```

On Windows PowerShell: `$env:ADMIN_PIN="choose-something"` before starting the server.

### Web admin page

Open `http://<server>:8000/admin` in a browser and sign in with the admin PIN. From there:

- **Photos**: upload photos from your computer or phone (pick several, or drag them onto
  the page; iPhone HEIC photos work too). They go to the event chosen in the list, and faces
  are sorted just like booth photos. Hide, show, star or delete photos, one at a time or many
  at once. Turn on "Approve new photos" and new photos wait, hidden, until you approve them.
  **Group by** sorts the photos under headings: hour, day, who took it, person in the photo,
  how many people, status, shape (upright or wide), or starred; "Select these" picks a whole group.
- **Team**: team members ask for access in the phone app, which sends you a WhatsApp message
  with their name and a 4-digit code. Check the code and the number it came from, then
  approve. Approved phones can take and upload photos and nothing else; each photo shows who
  took it. Remove a phone at any time. Set your WhatsApp number here first.
- **Gallery access**: close the gallery with a "back soon" message, lock it with a guest
  PIN (typed once per phone), set a time when the link stops working, and turn guest
  downloads on or off.
- **Live screen**: turn it on or off, give it its own PIN, set seconds per photo, show only
  starred photos, pick a theme, or tick several themes that take turns on the screen (each stays for 1 minute to 1 hour, one after another or in a random order, and every screen changes at the same moment) (five animated Christmas looks made for a TV across the room: Attitude of Gratitude, Winter Wonderland, Silent Night, Merry & Bright and Warm Wishes, plus Elmeasure (company blue and green) and twelve Elmeasure Christmas looks in the same colours (snow, string of lights, green star, pine branches, ornaments, gift ribbon, night skyline, circuit trees, white, wreaths, candy stripes, northern lights), Gold, Party, Bright and Plain), pick a layout and photo size (see Live screen above), and set the title and message.
  With a live screen PIN, the screen keeps working while the gallery is closed or locked.
- **Events**: start, rename, switch and delete events, with a QR code, gallery link and ZIP per event.
- **People**: rename, merge, delete, and download a person's photos as a ZIP. Sort by most or fewest photos, name, no name first, or newest first.
- **Merge faces**: the quick way to tidy up when one person was found twice (glasses on and
  off, a turned head). *Look-alikes* shows pairs whose faces are alike, most alike first, with
  their clearest faces side by side: tap **Same person, merge** or **Not the same** (on a
  laptop, press Y or N). "Not the same" pairs aren't suggested again. *Pick a person* shows
  everyone else, most like the chosen person first: tick the ones who are the same and merge
  them in one go. The person with a name, or with more photos, keeps the merged photos.
- **Overview**: photo, people and storage counts, and "delete everything".

Starred photos also show under "★ Highlights" in the guest gallery. The app keeps working
with its PIN whatever the gallery settings are. Without `ADMIN_PIN`, a closed or locked
gallery also blocks the app's photo lists, and anyone on the network can open the admin page.

### Events

Each event keeps its own photos and people (the same face at two events is two people).
New photos go to the current event, and the gallery and live screen show it. Manage
events on the admin page.
Data from before events existed moves into an event called "My event".

| Variable | Default | Meaning |
| --- | --- | --- |
| `DATA_DIR` | `server/data` | Where the database, photos and thumbnails are stored |
| `FACE_MODEL` | `buffalo_l` | InsightFace model pack |
| `FACE_MATCH_THRESHOLD` | `0.5` | Similarity needed to count as the same person. Lower merges more, higher splits more |
| `FACE_MIN_SCORE` | `0.6` | Faces the detector is less sure about are ignored |
| `MAX_UPLOAD_MB` | `20` | Largest upload accepted |
| `MAX_IMAGE_SIDE` | `2048` | Photos are downscaled to this size |
| `ADMIN_PIN` | (none) | When set, uploads and all changes need it in the `X-Admin-Pin` header |
| `CORS_ORIGINS` | `*` | Comma-separated origins allowed to call the API from a browser |

### API

🔒 needs the admin PIN when one is set. 📱 also works for an approved team phone, which sends
its key in the `X-Device-Token` header (uploads and the live-screen countdown only). Lists default to the current event; pass
`event=` for another. `include_hidden=true` (🔒) also lists hidden photos.

| Method | Path | |
| --- | --- | --- |
| `GET` | `/` · `/live` | The guest gallery, and the live screen |
| `GET` | `/gallery-qr.svg` | QR code for the gallery at the address the request came to |
| `GET` | `/health` | `{"status": "ok", "pin_required": …}` |
| `GET` | `/admin` | 204 when the `X-Admin-Pin` header is right, else 401. A browser without the header gets the admin page |
| `POST` 🔒 · `DELETE` | `/admin/session` | Sign the admin page in (a cookie that lets it load hidden images) · out |
| `GET` · `PUT` 🔒 | `/admin/settings` | Gallery, live screen and approval settings · change some of them |
| `POST` 🔒 | `/admin/pin` | Change the admin PIN (`current`, `new`). It stays changed until `ADMIN_PIN` in the server's settings is changed |
| `GET` · `POST` 🔒 | `/live/show` | The photos picked for the live screen · put photos on it: `ids` show next; with `only: true` nothing else shows until it is called again (an empty list goes back to all photos) |
| `GET` 🔒 | `/admin/stats` | Counts, last upload and disk space |
| `GET` · `POST` | `/access` | What this visitor may see (`gallery`: open, pin, closed or expired) · enter a PIN: `{"pin": "…", "scope": "gallery"}` or `"live"` |
| `GET` | `/live/config` | The live screen's settings and whether it needs a PIN |
| `GET` | `/live/music/{name}` | One of the host's music files, while the live screen is open |
| `GET`, `POST` | `/admin/music` | List or upload music files for the live screen (admin) |
| `DELETE` | `/admin/music/{name}` | Delete a music file (admin) |
| `POST` 🔒 | `/photos/bulk` | `{"ids": [1, 2], "action": "hide"}`; actions: hide, show, approve, star, unstar, delete |
| `POST` 🔒📱 | `/photos` | Upload a photo (multipart field `file`); returns the faces and who they were filed under, and `device_id` for a team phone |
| `POST` | `/team/requests` | A team phone asks for access: `{"name": "Priya", "phone": "+91 98450 12345"}`. Returns a 4-digit `code`, a `whatsapp_url` with the request written out, and the phone's secret `token` (only here) |
| `GET` 📱 | `/team/me` | This phone's request: `waiting` or `approved`; 401 once it was declined or removed |
| `GET` 🔒 | `/admin/team` | Requests and approved phones, with name, phone number, code and photo count |
| `POST` 🔒 · `DELETE` 🔒 | `/admin/team/{id}/approve` · `/admin/team/{id}` | Approve a request · decline it or remove a phone (its details are deleted, its photos stay) |
| `GET` | `/photos` | Photos, newest first (`limit`, `offset`, `status=starred`; `pending` or `hidden` 🔒). Repeat `person=` to get only photos with all those people. The total is in the `X-Total-Count` header |
| `GET` | `/photos.zip` | The same photos (with `person=`) as one zip file |
| `GET` | `/photos/{id}` · `/photos/{id}/image` | One photo, or its image (`?download=true` to save it as a file) |
| `GET` | `/photos/{id}/preview` | A smaller copy: 720 px for grids, `size=view` 1280 px for the photo viewer, `size=screen` 1920 px for a TV. WebP for browsers that accept it, else JPEG. Use the `preview_url` and `view_url` the photo lists give: their `?v=` tag lets browsers keep the image |
| `PATCH` 🔒 | `/photos/{id}` | Hide from guests or show (approve) again: `{"hidden": true}`; star: `{"starred": true}`. A team phone (`X-Device-Token`) may do this for photos it uploaded itself; it can't show a photo while the host approves photos |
| `DELETE` 🔒 | `/photos/{id}` | Delete a photo; people left with no photos are removed |
| `POST` | `/search` | Who is in this selfie (multipart `file`)? `{"person_id": 3, "faces_found": 1}`; nothing is stored |
| `GET` | `/persons` | Everyone found, most photographed first (`latest_photo_id` tells when each was last seen) |
| `GET` | `/persons/{id}` | One person with all their photos |
| `PATCH` 🔒 | `/persons/{id}` | Rename: `{"name": "Asha"}` |
| `POST` 🔒 | `/persons/{id}/merge` | Same person found twice: `{"into": 7}` moves all their faces to 7 |
| `GET` 🔒 | `/admin/look-alikes` | People who may be the same person: `{"people": {...}, "pairs": [{"a": 3, "b": 9, "score": 0.42}]}`, most alike first. `?person=3` lists everyone, most like 3 first; `event`, `limit` |
| `POST` 🔒 | `/admin/look-alikes/not-same` | `{"a": 3, "b": 9}`: different people, stop suggesting them |
| `DELETE` 🔒 | `/persons/{id}` | Delete a person and every photo they are in, group photos included |
| `GET` | `/faces/{id}/thumb` | Square face thumbnail |
| `PATCH` 🔒 | `/faces/{id}` | Fix who a face is: `{"person_id": 7}`, or `null` for someone new |
| `GET` | `/event` | The current event's id and name (`?id=` for another) |
| `GET` · `POST` 🔒 | `/events` | All events with counts · start a new one (it becomes current): `{"name": "Wedding"}` |
| `PATCH` 🔒 | `/events/{id}` | Rename or make current: `{"name": "…", "active": true}` |
| `DELETE` 🔒 | `/events/{id}` | Delete an event with all its photos and people |
| `DELETE` 🔒 | `/data?confirm=everything` | Delete every event, photo and person |

### Tests

```bash
cd server
pytest                                         # fast, uses a fake face engine
RUN_MODEL_TESTS=1 pytest tests/test_model.py   # real InsightFace model
```

## Sharing outside the party Wi-Fi

Guests share photos with the WhatsApp button, a copied link, or a QR code. Those links use the
address the guest opened, so by default they only work on the party Wi-Fi. If the gallery can be
reached from the internet (for example through a tunnel), paste its https address into
**Admin → Gallery access → Public gallery address**. Shared links and QR codes then use that
address, and a shared photo link shows a preview in WhatsApp. An open gallery is needed for the
preview: a gallery PIN keeps photos private, so the preview is left out.

### Putting the gallery online with your Cloudflare domain

A Cloudflare Tunnel connects the server PC to your domain without opening ports on the office
router, and Cloudflare provides the https certificate.

1. Start the server on the office PC with an admin PIN. Once the gallery is public, anyone
   could reach it, so the PIN matters: `ADMIN_PIN=choose-something uvicorn app.main:create_app --factory --host 0.0.0.0 --port 8000`
2. In the Cloudflare dashboard, open **Zero Trust → Networks → Tunnels → Create a tunnel**
   (type *Cloudflared*), name it, and run the install command it shows on the server PC. That
   installs `cloudflared` as a service, so it starts again after a reboot.
3. Add a **Public hostname**, for example `photos.yourdomain.com`, with service `HTTP` and URL
   `localhost:8000`.
4. Open `https://photos.yourdomain.com/admin`, sign in, and put `https://photos.yourdomain.com`
   in **Gallery access → Public gallery address**.
5. In the phone app, set the server address to `https://photos.yourdomain.com` so the booth
   uploads from anywhere. Phones on the office Wi-Fi can keep using the LAN address.

Don't put Cloudflare Access (login) in front of the gallery, or guests will hit a sign-in page.
Use the gallery PIN or link expiry on the admin page to control who sees the photos instead.

### Caching

Guests' phones keep photos, faces, scripts and styles, so the gallery opens fast the second
time. You don't need to set anything up:

- Image addresses from the server end in a `?v=` tag. Phones keep those images, and a photo
  you hide or delete drops out of the gallery straight away, because the photo list itself is
  always fresh.
- While the gallery is open to everyone (no gallery PIN, no end date), photos are marked
  *public*, so Cloudflare may keep a copy for a day and hand it to the next guest itself.
  With hundreds of guests this takes most of the work off the server and the office
  internet line. Cloudflare only does this once you add a cache rule: **Caching → Cache
  Rules → Create rule**, *URI Path* **contains** `/preview` **or** *ends with* `/image`
  **or** *ends with* `/thumb`, then **Eligible for cache** (leave the times on "use the
  cache-control header"). Without the rule nothing changes. Keep the rule to those three
  path checks: joined to a hostname check with *Or*, it would cover the whole site. Every
  other answer from the server is marked *private* in any case, so a rule that is too wide
  can't make Cloudflare keep a page, a list or a setting.
- With a gallery PIN or an end date, when the gallery is closed, and for hidden photos,
  photos are marked *private*: Cloudflare never keeps a copy. A photo you hide or delete
  after guests have seen it can stay reachable by its direct link for up to a day (and in
  the browsers that already loaded it); to be sure, use **Caching → Purge everything**.
- Scripts and styles get a new tag when the server is updated, so phones and Cloudflare pick
  up the new version on the next visit, with no need to clear any cache.
- Photos are sent as small as they can be: grids get a 720 px copy and the photo viewer a
  1280 px one (the full photo is only sent for **Save**), as WebP on phones that support it.
  These copies are made right after each upload, so nobody waits for them.
- Don't add a Cloudflare cache rule that caches everything: it would serve photos to people
  without the gallery PIN.

## Run the app

The phone app is for the photo team: it takes and uploads photos, and shows People and
Photos to look at. Everything else (names, hiding, deleting, events) is on the admin page.

```bash
cd app
flutter pub get
flutter run --dart-define=PUBLIC_URL=https://your-gallery-domain
```

- The server's addresses are built in: `LAN_URL` (default `http://192.168.41.226`, the
  office server) is tried first, with a 2 second wait, and `PUBLIC_URL` (the gallery's
  https address through Cloudflare) when that doesn't answer. Set both with
  `--dart-define`. There is no address to type in the app.
- Development: `--dart-define=API_BASE_URL=http://10.0.2.2:8000` uses one address for
  everything (`10.0.2.2` is the computer, seen from the Android emulator).
- The app allows plain `http` for the office address (Android `usesCleartextTraffic`).

Tests: `flutter analyze && flutter test`

### Phone app

- **Android:** download the APK from the `downloads` branch and open it on the
  phone (allow installing from your browser or file app when asked). Build it with
  `flutter build apk --release --dart-define=PUBLIC_URL=https://your-gallery-domain`.
  Release builds are signed with the debug key until a release key is set up, which is
  fine for installing directly but not for the Play Store.
- **iOS:** needs a Mac with Xcode. Open `app/ios/Runner.xcworkspace`, choose your team
  under Signing & Capabilities, then `flutter run --release` on a connected iPhone, or
  `flutter build ipa` to distribute through TestFlight (needs an Apple Developer account).

### Team phones

1. Host: on the admin page, Team → set your WhatsApp number (once).
2. Team member: install the app, type your name and WhatsApp number, tap **Ask the host**.
   WhatsApp opens with the request written out to the host; send it. The app shows a
   4-digit code and waits.
3. Host: the message has a link to the request on the admin page. Check that the code and
   the number it came from match, then **Approve**. The app moves on by itself.
4. The phone can now take and upload photos (each photo shows who took it on the admin
   page). Remove a phone on the admin page at any time: it stops uploading straight away
   and the app goes back to asking. Settings → Take this phone off the team does the same
   from the phone.

### Photo booth

1. Make sure the phone is on the team (above) and has Wi-Fi or mobile data.
2. Pair the Bluetooth shutter remote with the phone in the phone's Bluetooth settings.
3. On Add photo, open **Photo booth**. The screen shows the live camera and stays on.
4. Each press of the remote takes a photo. It uploads in the background while the booth
   keeps shooting; the pill at the bottom shows what's uploading. If the server can't be
   reached, photos wait on the phone and upload when it's back.
5. Guests scan the QR code on screen to open the gallery (the public address when one is
   set on the admin page). The QR button hides it.
6. Optional: open the live screen (`/live`) on a TV by the booth.

Notes:
- Remotes act as a keyboard. Volume up (the usual one), volume down, Enter, Space, the
  camera key and play/pause all take a photo, and the volume doesn't change while the
  booth is open. Presses less than 0.8 s apart count as one.
- The timer button sets a countdown: off, 3 or 5 seconds, so whoever holds the remote
  can put it away before the photo. The choice is remembered.
- The back camera is used by default (better photos). The switch button changes to the
  front camera, so people can see themselves, and the choice is remembered.
- Leaving the booth asks first, and warns if photos are still uploading.
- If the host removes the phone, the status pill says so; tap it to ask again.
- Remotes work on Android. iPhones keep volume buttons to themselves, so on iOS only
  remotes that send Enter or Space work; use the on-screen button otherwise.

### Admin on the phone

In the app, **Settings → Admin** opens the host's admin page inside the app. It asks for
the admin PIN every time: the sign-in is forgotten when you close the page, and after the
app has been out of sight for two minutes. The lock button at the top locks it at once.
The PIN is never saved on the phone. Uploading a logo or music and downloading zips
need the admin page in a normal browser.

### DSLR mode

Shoot with a proper camera: the camera sends each photo to a team phone, and the phone
uploads it by itself, so DSLR photos show on the live screen within seconds.

1. In the camera menu, set the image quality to **JPEG** (or JPEG + RAW). RAW files
   (.CR3, .NEF, .ARW) can't be read by the server and are skipped.
2. Get each photo onto the phone as it is taken:
   - Wireless: the camera maker's app (Canon Camera Connect, Nikon SnapBridge, Sony
     Creators' App) with automatic transfer turned on ("send to smartphone after shooting").
   - Cable: a USB-C (OTG) cable from the camera to the phone, and a tethering app that
     saves each shot to the phone's gallery.
3. On Add photo, open **DSLR mode** and allow the app to see all photos. Under "Photos
   from", pick the camera app's folder, so screenshots and other photos aren't sent.
4. Keep the screen open (it stays on). Each new photo is shrunk to about 2048 px on the
   phone and uploaded, oldest first; the card shows what's waiting and how many are
   uploaded. Photos already on the phone when DSLR mode opens are not sent.

Notes:
- If the server can't be reached, photos wait and upload when it's back.
- With the camera on the USB cable, the app itself copies each JPEG from the camera to
  `Pictures/Face Gallery` on the phone and uploads it. The switch **Keep photos on this
  phone** decides what happens next: off (the usual), the phone's copy is removed after
  it uploads, to save space; on, it stays in that folder. The camera's own card is never
  changed. Pause, an alarm when the cable is out, and "Send missed photos" are on the
  same screen.
- **Last photos**: the photos just uploaded show in a row. Tap one to star it (a
  highlight) or to take it off the gallery and the live screen, for blinks and bad
  shots; it isn't deleted, and you can put it back.
- **Send photos from this phone**: choose older photos, or ones from another app, and
  they upload through the same queue.
- The alarm also sounds when the phone is almost full or the battery is under 15 %.
- You can turn the screen off or open another app: uploading carries on, with a
  notification that says how many photos went. Don't swipe the app away.
- The live screen's "Smile!" countdown only comes from the photo booth.
- Android only (iPhones don't let apps watch the photo library this way).

### Look and feel

A calm grey-green palette ("eucalyptus") with one accent, heather, kept for faces only:
face outlines on photos, the selected face, and new people. Names and titles use
Literata, controls use Figtree. Both fonts are bundled in `app/assets/fonts` under the
SIL Open Font License (licence files alongside), so the app needs no font CDN.
Colours, type and shapes live in `app/lib/theme.dart`. Light and dark follow the device.

## Next steps

- Sign-in, so each user only sees their own photos.
- Store photos in object storage and embeddings in a vector database (e.g. Postgres with pgvector) once there are many photos.
