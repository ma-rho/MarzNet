#!/bin/bash
# Publishes MarzNet's server, database and file rules, and indexes to the TEST project.
# It never touches the live one.
cd "$(dirname "$0")/.." || exit 1
stop() { printf '\n%s\n' "$1"; read -r -p "Press Return to close."; exit 1; }

# Finds Node wherever it was installed: by its own installer, Homebrew, or a
# version manager, whose settings a double-clicked file does not get.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.volta/bin"
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
find_node() {
  command -v npm >/dev/null && return
  local bin
  while IFS= read -r bin; do
    [ -x "$bin/npm" ] && export PATH="$bin:$PATH" && return
  done < <(ls -d "$NVM_DIR"/versions/node/*/bin \
    "$HOME"/.local/share/fnm/node-versions/*/installation/bin \
    "$HOME/Library/Application Support"/fnm/node-versions/*/installation/bin 2>/dev/null | sort -rV)
  return 1
}
if ! find_node && [ -s "$NVM_DIR/nvm.sh" ]; then
  echo "Installing Node with nvm..."
  . "$NVM_DIR/nvm.sh" --no-use
  nvm install --lts
  find_node
fi
if ! find_node && command -v brew >/dev/null; then
  echo "Installing Node, which publishing needs..."
  brew install node
fi
if ! find_node; then
  open "https://nodejs.org/en/download"
  stop "Node could not be found. On the page that just opened, use the macOS Installer (.pkg) button, then open this file again."
fi
echo "Using Node $(node --version)."

firebase() { npx --yes firebase-tools@14 "$@"; }

# Where emails come from, and who the test server may write to. Kept on this
# Mac only, as the repository is public. Delete the file to be asked again.
email_settings="functions/.env.marznet-test"
if ! grep -q '^EMAIL_SENDER=.' "$email_settings" 2>/dev/null; then
  printf '\nEmail settings, asked once.\n'
address='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
  is_email() { [[ "$1" =~ $address ]]; }
  ask() {
    local answer
    while true; do
      read -r -p "$1 " answer
      answer="${answer//[[:space:]]/}"
      is_email "$answer" && break
      echo "That is not an email address. Please try again." >&2
    done
    printf '%s' "$answer"
  }
  from="$(ask "Send emails from (an address at the domain you set up in Brevo):")"
  own="$(ask "Your own email address, which gets the test emails:")"
  printf 'EMAIL_SENDER=%s\nEMAIL_SUPPORT=%s\nEMAIL_TEST_LIST=%s\n' "$from" "$from" "$own" > "$email_settings"
fi

# Lets the app show the payment form. It cannot move money, so it is not secret.
if ! grep -q '^STRIPE_PUBLISHABLE_KEY=.' "$email_settings" 2>/dev/null; then
  printf '\nStripe, asked once. In Stripe, with test mode on, copy the PUBLISHABLE key. It starts with pk_test_.\n'
  while true; do
    read -r -p "Publishable key (or just press Return to do this later): " stripe_key
    stripe_key="${stripe_key//[[:space:]]/}"
    [ -z "$stripe_key" ] && break
    if [[ "$stripe_key" =~ ^pk_test_[A-Za-z0-9_]+$ ]]; then
      printf 'STRIPE_PUBLISHABLE_KEY=%s\n' "$stripe_key" >> "$email_settings"
      break
    fi
    echo "That is not a test publishable key. It has to start with pk_test_."
  done
fi

# Where people go after paying on the website, and what emails link to.
if ! grep -q '^SITE_URL=' "$email_settings"; then
  printf 'SITE_URL=https://marznet-test.web.app\n' >> "$email_settings"
fi

echo "Preparing the server..."
npm --prefix functions install --no-fund --no-audit ||
  stop "The server's parts could not be downloaded. Check your connection, then try again."

echo "Checking your Google sign-in. A browser may open: use the account that owns marznet-test."
firebase login || stop "You are not signed in yet. Open this file again to retry."

# The server names these keys, so they have to exist. "none" means there is no
# account yet: Royal Mail and InPost then show no price, nobody can pay,
# arrival times come from distance alone, and new sounds are only compared with
# the ones on MarzNet.
for name in SENDCLOUD_KEY STRIPE_SECRET_KEY GOOGLE_ROUTES_KEY AUDD_KEY; do
  if ! firebase functions:secrets:get "$name" --project marznet-test >/dev/null 2>&1; then
    echo "Making a place for $name..."
    printf 'none' |
      firebase functions:secrets:set "$name" --project marznet-test --data-file - --force ||
      stop "The place for $name could not be made. Copy the text in this window and send it to Claude."
  fi
done

echo "Publishing to marznet-test. The first time takes a few minutes."
publish() {
  firebase deploy --project marznet-test --only functions,firestore:rules,firestore:indexes,storage
}
# The first time, Google may still be setting things up when the server
# arrives, and refuse part of it. Parts that did arrive are not sent again.
if ! publish; then
  printf '\nPart of the server was refused, which is common the first time.\n'
  echo "Waiting two minutes, then trying once more. Leave this window open."
  sleep 120
  publish || stop "Publishing did not finish. Copy the text in this window and send it to Claude."
fi

# Google can leave out a part without the whole thing failing. Then a button
# in the app or on the website does nothing, so this makes sure they all arrived.
missing() { firebase functions:list --project marznet-test --json 2>/dev/null | node tool/missing_functions.mjs; }
echo "Checking that every part arrived..."
left="$(missing)" || stop "The list of what is published could not be read. Copy the text in this window and send it to Claude."
if [ -n "$left" ]; then
  echo "These did not arrive: $left"
  echo "Sending them again..."
  firebase deploy --project marznet-test --only "functions:${left//,/,functions:}"
  left="$(missing)" || stop "The list of what is published could not be read. Copy the text in this window and send it to Claude."
  [ -z "$left" ] || stop "Google did not accept these parts: $left. Copy the text in this window and send it to Claude."
fi

printf '\nThe test server is published. Give Google about five minutes to switch it on before you try it.\n'
read -r -p "Press Return to close."
