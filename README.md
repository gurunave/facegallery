# Face Gallery downloads

Android preview build of Face Gallery, from the `claude/mobile-builds` branch (commit 4b8be70) (calm redesign + server address setting). Not merged into `main` yet.

**Install:** download [face-gallery-1.0.0-preview.apk](face-gallery-1.0.0-preview.apk?raw=1) on an Android phone (Android 7 or later) and open it. Allow installing from your browser or file app when Android asks.

**First start:** tap the server button on Add photo, enter the address of the computer running the server (for example `http://192.168.1.10:8000`), tap Check connection, then Save address. Run the server with `--host 0.0.0.0` so the phone can reach it, and keep both on the same network.

**Notes**
- Signed with a debug key: fine for installing directly, not for the Play Store. Installing a future build signed with a release key will need this one uninstalled first.
- No iOS build: that needs a Mac with Xcode and an Apple Developer account (see the README).

SHA-256: `7a0e991e50c54dee5b4a51fc7344007d731247ef38b929557727c28303f756bb`
