# How Reflect works

Reflect is a Flutter app (Riverpod for state, go_router for navigation, fl_chart for statistics, pdf for the year book). Encryption, storage, backup and updates come from [secure-suite-core](https://github.com/MalicKAbdullah/secure-suite-core).

## Keys

The data key is derived from the password with Argon2id and a random salt. The password is not stored. A password is checked by decrypting a known value with the derived key, which AES-GCM rejects if the key is wrong. After 5 wrong attempts there is a 30 second wait that doubles with each further failure, up to 15 minutes.

The recovery key wraps the data key, and only the wrapped form is stored. Changing the password changes the data key, so a new recovery key is issued afterwards. With fingerprint unlock on, the data key is kept in secure storage backed by Android Keystore and released after a biometric prompt.

## Entries, photos and files

Entries are stored encrypted with AES-256-GCM. Photos are decoded, downscaled to at most 1600 pixels on the longest side, re-encoded as JPEG and stored as one encrypted file each. Text that has not been saved is stored encrypted when the app locks, and the editor opens with it again after unlocking.

An entry has one date. It is the time of writing unless another day or time is chosen, and the timeline, calendar, On this day, statistics and year book all go by it.

Attached files keep their contents and name. Each file is encrypted under a random key of its own, which is stored in the encrypted journal together with the file's name, type and size. A new password encrypts the journal and those keys again and leaves the files as they are. The contents are split into chunks of 64 KB, each encrypted with AES-256-GCM. The nonce holds the chunk's number and marks the last one (the STREAM construction, as in the age format), so a file with a chunk changed, moved or missing is refused. Files of any size are read and written a chunk at a time, on Android with the phone's own AES.

## Locking

The session locks when Android pauses the app, and after the chosen idle time (30 seconds, 1, 2 or 5 minutes). While a large file or a backup is being worked on, the idle time waits and the screen stays on. Locking clears the key and the decrypted photo cache. Decrypted copies made for the camera, for sharing or for opening a file in another app are deleted on return to the app, and any left over are deleted at the next unlock.

## Backups and year book

A backup holds entries, photos and files encrypted under its own passphrase. Each photo and file is encrypted by itself, so damage to one leaves the rest readable, and Reflect says how many are missing or damaged before anything is restored. Backups of older versions can be restored. An older version cannot restore a backup of format 3 and says that it needs a newer Reflect. Import can merge with the journal or replace it. The year book PDF is rendered on the phone with up to 4 photos per entry and a bundled emoji font. Attached files are not printed.

## Store build

`flutter build apk --release --dart-define=OFFLYNE_STORE=fdroid` removes the update check, for stores that deliver updates themselves.
