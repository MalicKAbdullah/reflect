# How Reflect works

Reflect is a Flutter app (Riverpod for state, go_router for navigation, fl_chart for statistics, pdf for the year book). Encryption, storage, backup and updates come from [secure-suite-core](https://github.com/MalicKAbdullah/secure-suite-core).

## Keys

The data key is derived from the password with Argon2id and a random salt. The password is not stored. A password is checked by decrypting a known value with the derived key, which AES-GCM rejects if the key is wrong. After 5 wrong attempts there is a 30 second wait that doubles with each further failure, up to 15 minutes.

The recovery key wraps the data key, and only the wrapped form is stored. Changing the password changes the data key, so a new recovery key is issued afterwards. With fingerprint unlock on, the data key is kept in secure storage backed by Android Keystore and released after a biometric prompt.

## Entries and photos

Entries are stored encrypted with AES-256-GCM. Photos are decoded, downscaled to at most 1600 pixels on the longest side, re-encoded as JPEG and stored as one encrypted file each. Text that has not been saved is stored encrypted when the app locks, and the editor opens with it again after unlocking.

## Locking

The session locks when Android pauses the app, and after the chosen idle time (30 seconds, 1, 2 or 5 minutes). Locking clears the key and the decrypted photo cache. Decrypted copies made for the camera or for sharing are deleted on return to the app, and any left over are deleted at the next unlock.

## Backups and year book

A backup holds entries and photos encrypted under its own passphrase. Import can merge with the journal or replace it. The year book PDF is rendered on the phone with up to 4 photos per entry and a bundled emoji font.

## Store build

`flutter build apk --release --dart-define=OFFLYNE_STORE=fdroid` removes the update check, for stores that deliver updates themselves.
