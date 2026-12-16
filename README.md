# Face Gallery downloads

## Christmas event build: 1.5.1

[face-gallery-1.5.1.apk](face-gallery-1.5.1.apk?raw=1): for the event's own server.

New in 1.5.1: **Settings → Admin** opens the host's admin page inside the app. It asks for the admin PIN every time and never saves it.

New in 1.5.0, in DSLR mode, for the photographer:

- **Last photos**: the photos just uploaded show in a row. Tap one to star it, or to take it off the gallery and the live screen (blinks, bad shots); you can put it back.
- **Send photos from this phone**: choose older photos and they upload too.
- The alarm also sounds when the phone is almost full or the battery is low.
- Turn the screen off or open another app: uploading carries on (a notification shows the count). Don't swipe the app away.

Install it over 1.5.0 or earlier (same key). The first time, allow notifications when the phone asks.

Older: [face-gallery-1.5.0.apk](face-gallery-1.5.0.apk?raw=1), [face-gallery-1.4.4.apk](face-gallery-1.4.4.apk?raw=1), [face-gallery-1.4.3.apk](face-gallery-1.4.3.apk?raw=1).

SHA-256: `bd21b39657eda4cae8e6e51b3116d6ff8901e8168a6146d3858fa1cc9eaf15d3`

## Christmas event build: 1.4.2 (older test build)

[face-gallery-1.4.2.apk](face-gallery-1.4.2.apk?raw=1): like 1.4.1 (it sends photos to the event's own server), and DSLR mode now reads new photos straight from a camera plugged into the phone with an OTG cable. Install it over 1.4.1, 1.4.0 or 1.3.0 (same key). New and not yet tried on a real camera.

SHA-256: `e3d0fc73a1b1ef4118803b48eb6ee099d5a4fe470ab3a3fd1cbebc31a159b449`

## Christmas event build: 1.4.1

For the Christmas celebration only: [face-gallery-1.4.1.apk](face-gallery-1.4.1.apk?raw=1). It is the same app as 1.4.0, but it sends photos to the event's own server. Install it over 1.4.0 or 1.3.0 (same key), then ask the host for access once: the event server starts with no approved phones.

SHA-256: `306f324df5783dd53d5b02a2b9d9ad3cb55f7591ddfa4f5a9d54605d2bcf9f00`

Android app for the **photo team**: Face Gallery 1.4.0, from `main` (commit bc5cdbb, PR #29).

**Install:** download [face-gallery-1.4.0.apk](face-gallery-1.4.0.apk?raw=1) on an Android phone (Android 7 or later) and open it. Allow installing from your browser or file app when Android asks.

**Have 1.3.0?** Just install 1.4.0 over it: same key, and the phone stays approved.
**Had 1.2.x on the phone? Uninstall it first.** 1.2.x was signed with an old key, so Android won't install over it.

**First start:** type your name and WhatsApp number and tap **Ask the host**. WhatsApp opens with your request; send it to the host. The app shows a 4-digit code and waits. Once the host approves you on the admin page, the camera opens by itself. Nothing else to set up: the app finds the server on the office network, or over the internet anywhere else.

**New in 1.4.0**
- **DSLR mode**: connect a camera to the phone (USB cable or the camera's own app), open DSLR mode, and every new photo the camera sends to the phone is uploaded by itself. Choose which album to watch; RAW files are skipped (shoot JPEG or RAW+JPEG). The phone stays awake, and photos that fail to send wait and try again.
- The app asks once for access to the phone's photos, only for DSLR mode.

**Also in the app (since 1.3.0)**
- Take photos, Photo booth (Bluetooth remote, countdown, front/back camera, QR code for guests), and look through People and Photos.
- Phones ask the host for access over WhatsApp; the host approves or removes each phone on the admin page (Team tab).

**Notes**
- Needs the server from `main`.
- Signed with a debug key: fine for installing directly, not for the Play Store.
- No iOS build: that needs a Mac with Xcode and an Apple Developer account (see the README).

SHA-256: `3afb9b761fd0456cdc200658de0743142da0a07ba82e2a0d6eeef60373dc3ba5`

Older versions: [face-gallery-1.3.0.apk](face-gallery-1.3.0.apk?raw=1), [face-gallery-1.2.1.apk](face-gallery-1.2.1.apk?raw=1) (admin features, PIN; signed with the old key).
