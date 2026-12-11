# Face Gallery downloads

Android app for the **photo team**: Face Gallery 1.3.0, from branch `claude/app-team-access` (commit 63b1b8d).

**Install:** download [face-gallery-1.3.0.apk](face-gallery-1.3.0.apk?raw=1) on an Android phone (Android 7 or later) and open it. Allow installing from your browser or file app when Android asks.

**Had 1.2.x on the phone? Uninstall it first.** 1.3.0 is signed with a new key, so Android won't install it over the old app.

**First start:** type your name and WhatsApp number and tap **Ask the host**. WhatsApp opens with your request; send it to the host. The app shows a 4-digit code and waits. Once the host approves you on the admin page, the camera opens by itself. Nothing else to set up: the app finds the server on the office network, or over the internet anywhere else.

**New in 1.3.0**
- Made for the photo team: take photos, Photo booth (Bluetooth remote, countdown, front/back camera, QR code for guests), and look through People and Photos.
- Phones ask the host for access over WhatsApp; the host approves or removes each phone on the admin page (Team tab). No admin PIN in the app any more.
- Names, hiding, deleting and events moved to the admin page only.
- Server address is built in: no setting to type.

**Notes**
- Needs the server from `main` (with Team phones).
- Signed with a debug key: fine for installing directly, not for the Play Store.
- No iOS build: that needs a Mac with Xcode and an Apple Developer account (see the README).

SHA-256: `6dd98b60acc6903da16af99bda7ed82d5a909d6705d26dee75b1d7c73321bba0`

Older version: [face-gallery-1.2.1.apk](face-gallery-1.2.1.apk?raw=1) (admin features, PIN; signed with the old key).
