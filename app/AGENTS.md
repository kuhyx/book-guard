# What the app keeps, and what brings it back

A reading session must survive an update, a kill, a phone turned off, no
network, and the app removed and installed again, in any mix.
`app/test/src/session_survives_test.dart` plays those mixes.

## Where it lives

- App data lives in the support folder and survives `adb install -r`.
- Everything durable in the store is mirrored to `/sdcard/BookGuard/`
  (`backup_store.dart`, `MirroredStore`), which an uninstall leaves alone:
  reading position, font, drafts, outbox, captures, notes, journal and the
  last snapshot. Not the ebook's text, map and pictures: the PC sends
  them again.
- The snapshot is mirrored although the PC re-sends it too: with no network
  after a reinstall it alone knows of an open start the PC has read.
- The dufs login is copied to `/sdcard/BookGuard/login.json` in plain text
  (`login_store.dart`); the keystore alone dies with the app.

## How it comes back

- A fresh store restores from the mirror before the first screen, only
  filling names it lacks. The two photo journals are joined
  (`Journal.joined`): photos may have been taken before the access was given.
- A mirror that could not be read is never written over.
- The mirror needs "all files access", asked for once per install. While it
  is missing, `BackupCue` stands in the bar of the home and login pages.
  Granting it starts the app over, so the restore runs at once. By hand:
  `adb shell appops set com.kuhy.book_guard_app MANAGE_EXTERNAL_STORAGE allow`.
- `allowBackup` stays false: a Google copy restored after a reinstall would
  pass for the app's own newer state and overwrite the mirror.

## A refused photo does not end a session

On 2026-12-25 his camera app wrote a time the PC could not read. The PC
refused the start photo, the app took that for the last word, and the photo
of the last page of 25 read was offered as a new start.

- A start or stop the PC refused, though the phone knows its page, still
  decides the next step (`refusedOpen`), unless it was taken again, came too
  late, or an accepted session photo followed it.
- Its page and time go up once more (`resendRefused`, `type_page`).
- Every sidecar carries `taken_at`, the phone's own clock, for a photo with
  no readable EXIF time.
