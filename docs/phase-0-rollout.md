# Phase 0: secure and prepare

Nothing here takes effect until you deploy it. Try every step on a staging
Firebase project before production.

## What changed

- **Firestore rules:** chats, posts, comments, likes, follows and profiles can
  only be written by the person they belong to. Private chats follow the chat ID,
  so editing `participants` gives no access.
- **Private data:** email and age move to `users/{uid}/private/account`.
- **Usernames:** reserved in `usernames/{name}`, up to 20 characters.
- **Uploads:** all media goes to `user_uploads/{uid}/`; MP3 and WAV are allowed.
- **Navigation:** the Car tab is now Inbox. The ride and food pages stay in the
  repository but nothing opens them.
- **Secrets:** the Maps key is a placeholder and Android signing reads
  `android/key.properties`, which git ignores.

## Do these yourself

1. Replace the Google Maps key in Google Cloud. The old one stays in git history,
   so removing it from the files is not enough. If nothing uses it, delete it.
2. Create a staging Firebase project.
3. Compare the rules in the Firebase console with `firestore.rules` on `main`.
4. For release builds, copy `android/key.properties.example` to
   `android/key.properties` and fill it in.

## Test

    flutter pub get
    flutter analyze lib
    cd firebase_tools
    npm install
    npm run test:unit
    npm run test:rules      # needs Java 21 or newer

## Release order

The old app cannot sign up, comment or post under the new rules, and the new app
cannot sign up under the old ones. Release them together.

1. Export Firestore.
2. Sign in: `gcloud auth application-default login`
3. Dry run: `npm run migrate -- --project <id>`. Read what it reports.
4. Write: `npm run migrate -- --project <id> --apply`
5. `firebase deploy --only firestore:rules,firestore:indexes,storage --project <id>`
6. Release the new app build.
7. Repeat step 4 once, for anyone who signed up in between.

If the project has no real users yet, do steps 1 to 5 as soon as staging passes:
the current rules let any signed-in user read private chats.

To undo, redeploy the previous rules and app. Moved email and age values remain
in `private/account`; the export restores the originals if needed.
