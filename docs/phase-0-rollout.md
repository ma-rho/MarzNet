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

## Set up the new Firebase projects

**Android will not build until step 4 is done:** `google-services.json` still
describes the old app ID, `com.example.myapp`.

1. Create two projects: one for testing, one for live.
2. In each, turn on Authentication (Email/Password and Google), Firestore and
   Storage. Pick the Firestore location with care, as it cannot be changed;
   `europe-west2` is London. Set a budget alert.
3. Deploy the rules before anyone signs up:

       firebase deploy --only firestore:rules,firestore:indexes,storage --project <id>

4. Connect the app to the test project from the repository root:

       flutterfire configure --project=<test-id> --platforms=android,web \
         --android-package-name=com.marzz.marketplace

   Commit the updated `lib/firebase_options.dart`,
   `android/app/google-services.json` and `firebase.json`. iOS is added in phase 1.
5. For Google sign-in on Android, add your signing key's SHA-1 and SHA-256
   fingerprints to the Android app in the Firebase console, then repeat step 4.
6. App Check: `lib/main.dart` still has the old project's reCAPTCHA key. Create a
   new one before turning on enforcement.
7. For release builds, create a new signing key, copy
   `android/key.properties.example` to `android/key.properties` and fill it in.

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
