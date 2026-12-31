<div align="center">

<img src="assets/icon/icon.png" alt="Reflect icon" width="96">

# Reflect

A private journal for your thoughts, photos and moods over time.

[![Latest release](https://img.shields.io/github/v/release/MalicKAbdullah/reflect)](https://github.com/MalicKAbdullah/reflect/releases/latest)
[![MIT licence](https://img.shields.io/github/license/MalicKAbdullah/reflect)](LICENSE)
[Reflect on the Offlyne store](https://offlyne-store.vercel.app/reflect)

</div>

<table>
  <tr>
    <td width="33%"><img src="docs/pictures/1.webp" alt="Reflect: A private place for your day" width="100%"></td>
    <td width="33%"><img src="docs/pictures/2.webp" alt="Reflect: Write it down your way" width="100%"></td>
    <td width="33%"><img src="docs/pictures/3.webp" alt="Reflect: Keep the photo with the story" width="100%"></td>
  </tr>
</table>

Reflect is a free, open-source journal and diary app for Android. Write about your day, add photos and a mood, and look back over time. Your entries are locked with a password and stay on your phone. It needs no account.

## Features

- **Private journal**: only you can open your entries.
- **Writing**: headings, lists and quotes, with a mood and tags on each entry.
- **Photos**: add pictures from your gallery or camera.
- **Files**: attach PDFs or any other file, and open them in the app you like.
- **Dates**: set the date of an entry, to bring over a journal you kept elsewhere.
- **Search**: find words across everything you have written.
- **Calendar and On This Day**: look back by date.
- **Mood statistics**: see how your mood and writing change over time.
- **Writing habit**: a daily goal, a reminder and writing prompts.
- **Year book**: save a year of entries and photos as a PDF.
- **Recovery**: a recovery key helps if you forget your password.
- **Backup**: save a protected copy, by hand or on a schedule.

<table>
  <tr>
    <td width="33%"><img src="docs/pictures/4.webp" alt="Reflect: See how your month felt" width="100%"></td>
    <td width="33%"><img src="docs/pictures/5.webp" alt="Reflect: Go back to any day" width="100%"></td>
    <td width="33%"><img src="docs/pictures/6.webp" alt="Reflect: Find any moment again" width="100%"></td>
  </tr>
</table>

## Install

1. On your phone, open the [latest release](https://github.com/MalicKAbdullah/reflect/releases/latest).
2. Under Assets, download the file named `reflect-v<version>-arm64-v8a.apk`. It fits most phones made since 2017. If Android says the app is not compatible, download `reflect-v<version>-universal.apk`.
3. Open the downloaded file. Android says your browser is not allowed to install unknown apps. Tap Settings, allow it, go back and tap Install.
4. Google Play Protect may warn about an app it has not seen or ask to scan it. The source for this app is in this repository if you want to check it first.
5. Open Reflect, create a password of at least 6 characters, save a recovery key and write your first entry.
6. The app tells you when a new version is out. Tap the card to download it, then confirm the install. You can switch the check off in Settings.

## Privacy and permissions

Entries, titles, moods, tags, photos and files stay on the phone, encrypted with AES-256-GCM. The key is derived from your password with Argon2id and is cleared from memory when the app locks. If you turn on fingerprint unlock, a copy of the key is kept in storage protected by Android Keystore.

Reflect locks as soon as you leave it, and after 30 seconds to 5 minutes without a touch. Text you have not saved yet is kept encrypted and is there again when you unlock. A year book PDF is not encrypted: it goes to the app you share it with, and Reflect keeps no copy.

Android's own app backup and phone-to-phone transfer leave Reflect's files out. To keep a copy or move phones, use the encrypted backup inside Reflect.

Network requests:

- If you choose a backup folder that a cloud app syncs, that app uploads the encrypted backup.
- A link you tap in an entry opens in your browser.
- The app asks `api.github.com` for the latest version when it opens. You can switch this off in Settings.
- It downloads an update from GitHub only when you tap to update.

There are no accounts, ads, analytics or crash reporting.

| Permission | Why | Optional |
| --- | --- | --- |
| Internet | Update check and download | Used only for those |
| Biometrics, fingerprint | Unlock the journal | Yes |
| Notifications | The daily writing reminder | Yes |
| Run at boot | Set the reminder again after a restart | No |
| Vibrate | Reminder notifications | No |
| Install packages | Hand a downloaded update to Android's installer | Used only when you update |

## Limits

- If you forget your password, have no recovery key and have not turned on fingerprint unlock, the journal cannot be opened.
- It restores its own backup files only. It does not import from other journal apps.
- Releases are for Android only. There is no sync and no web version.
- No independent security audit has been published.

## Questions

### Can anyone else read my journal?

The entries are encrypted with your password, and Reflect sends them nowhere. Someone who knows your password, or can use a fingerprint enrolled on your phone when fingerprint unlock is on, can open it.

### Does Reflect work offline, without an account?

Yes. There is no account. It goes online only to check for and download updates, and you can switch the check off.

### What if I forget my password?

Use the recovery key to set a new one, or unlock with your fingerprint if you turned that on. Without either, the entries cannot be recovered.

### How do I move my journal to a new phone?

Create an encrypted backup, copy the file over and import it. You can merge it or replace what is there.

### Is Reflect free?

Yes. It is free, open source under the MIT licence, and has no ads or paid tier.

## Build from source

You need Flutter 3.41.3 and the Android SDK.

```sh
git clone https://github.com/MalicKAbdullah/reflect.git
cd reflect
flutter pub get
flutter test
flutter build apk --release
```

Without `android/key.properties` the release build is signed with your debug key, so it cannot update an installed copy from GitHub.

[How it works](docs/how-it-works.md) describes the design.

## More from Offlyne

- [OpenLock](https://offlyne-store.vercel.app/openlock): Keeps your private apps private. Lock any app with a PIN or fingerprint, keep its notifications private and choose when it locks.
- [Tessera](https://offlyne-store.vercel.app/tessera): Beautiful widgets for your home screen, from clocks and weather to battery and calendar, styled the way you like.
- [Vaultly](https://offlyne-store.vercel.app/vaultly): One safe place for your passwords, passkeys, cards and two-factor codes, ready to fill in when you sign in.
- [Aithra](https://offlyne-store.vercel.app/aithra): A private AI assistant that lives on your phone. Talk to it, ask about your photos and documents, and let it help with everyday tasks.
- [Budgetly](https://offlyne-store.vercel.app/budgetly): A complete picture of your money: spending, budgets, accounts and what you share with friends, all in one place.
- [Ledgerly](https://offlyne-store.vercel.app/ledgerly): Helps freelancers send invoices, follow payments and see what they earn.
- [DoseWise](https://offlyne-store.vercel.app/dosewise): Medication reminders for you and the people you care for.

## Licence

[MIT](LICENSE), copyright 2026 Abdullah Malik.
