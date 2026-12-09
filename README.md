# Face Gallery downloads

Android build of Face Gallery 1.1.0 with **photo booth** mode, from the `claude/photo-booth` branch (commit bf02b58). Not merged into `main` yet.

**Install:** download [face-gallery-1.1.0-booth.apk](face-gallery-1.1.0-booth.apk?raw=1) on an Android phone (Android 7 or later) and open it. Allow installing from your browser or file app when Android asks. It installs over the earlier preview (same signing key).

**First start:** tap the server button on Add photo, enter the address of the computer running the server (for example `http://192.168.1.10:8000`), tap Check connection, then Save address. Run the server with `--host 0.0.0.0` so the phone can reach it, and keep both on the same network.

**Photo booth:** pair the Bluetooth shutter remote with the phone, then open Photo booth on Add photo. Each press takes a photo and uploads it by itself. Guests scan the QR code on screen to open the gallery at the server's address.

**Notes**
- Signed with a debug key: fine for installing directly, not for the Play Store.
- No iOS build: that needs a Mac with Xcode and an Apple Developer account (see the README).

SHA-256: `3cc19fc0f06e1f211d1ec6848f68cc4f50125cad389318e2c9857a98e94d0583`
