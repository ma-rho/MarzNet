# Phase 0: secure and prepare

MarzNet is moving to new, empty Firebase projects, so there is no data to
migrate. Merging this changes no live project; nothing applies until deployed.

## What changed

- **Firestore rules:** chats, posts, comments, likes, follows and profiles can
  only be written by the person they belong to. Private chats follow the chat ID,
  so editing `participants` gives no access.
- **Private data:** email and age are stored in `users/{uid}/private/account`.
- **Usernames:** reserved in `usernames/{name}`, up to 20 characters.
- **Uploads:** all media goes to `user_uploads/{uid}/`; MP3 and WAV are allowed.
- **Navigation:** the Car tab is now Inbox. The ride and food pages stay in the
  repository but nothing opens them.
- **App ID:** `com.marzz.marketplace`.
- **Secrets:** the Maps key is gone and Android signing reads
  `android/key.properties`, which git ignores.
- **Firebase project:** `.firebaserc` has no default project, so a deploy must
  name one and cannot reach the old `marz-net` project by accident.

## Firebase projects

`marznet-test` and `marznet-live` were set up on 23 December 2026 with Firestore
in London (`europe-west2`), these Firestore rules and indexes, and email and
Google sign-in. The app in this branch connects to `marznet-test`.

Still to do:

1. **Storage:** upgrade both projects to the Blaze plan, create the default bucket
   and publish `storage.rules`. Uploads fail until then.
2. **Google sign-in on Android:** add your signing key's SHA-1 and SHA-256
   fingerprints to the Android app in the Firebase console, then download the
   updated `android/app/google-services.json`. The sign-in code itself is
   finished in phase 1.
3. **App Check:** `lib/main.dart` still has the old project's reCAPTCHA key. Create
   a new one before turning on enforcement.
4. **Release builds:** create a new signing key, copy
   `android/key.properties.example` to `android/key.properties` and fill it in.
5. **Live app:** register the apps in `marznet-live` before the first release.

To deploy later rule changes:

    firebase deploy --only firestore:rules,firestore:indexes,storage --project <id>

## Test

    flutter pub get
    flutter analyze lib
    cd firebase_tools
    npm install
    npm run test:rules      # needs Java 21 or newer

## Retire the old project

Delete `marz-net` once nothing in it is needed, and delete the old Google Maps
key in Google Cloud. Until then, deploy these rules to it as well: its details
are public in this repository.
