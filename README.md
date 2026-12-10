# Face Gallery downloads

Android build of Face Gallery 1.2.1, from `main` (commit 68ea916).

**Install:** download [face-gallery-1.2.1.apk](face-gallery-1.2.1.apk?raw=1) on an Android phone (Android 7 or later) and open it. Allow installing from your browser or file app when Android asks. It installs over earlier versions (same signing key).

**First start:** tap Settings (top right of Add photo), then Server address and PIN. Enter the address of the computer running the server (for example `http://192.168.1.10:8000`) and the admin PIN if the server has one, then Save. Run the server with `--host 0.0.0.0` so the phone can reach it, and keep both on the same network.

**New in 1.2.1**
- Photo booth saves photos the way the phone is held, so landscape shots are no longer saved upright.
- A wrong saved admin PIN no longer locks the booth out: the app explains the problem and the correct PIN works again.

**New in 1.2.0**
- Settings: events (start, switch, rename, delete), links to the guest gallery and live screen, delete everything.
- Admin PIN: set `ADMIN_PIN` on the server so only the app with the PIN can change things.
- Hide a photo from guests; delete a person; merge two people; hold a face to fix who it is.
- Photo booth countdown (off, 3 or 5 seconds).
- Guest gallery (server): Find my photos by selfie, Download all as zip, Share. Live screen at `/live`.

**Notes**
- The new features need the latest server from `main`.
- Signed with a debug key: fine for installing directly, not for the Play Store.
- No iOS build: that needs a Mac with Xcode and an Apple Developer account (see the README).

SHA-256: `02e42c49eed1a67d43353844424fed7d360faca5660621c8e44fea151913a885`
