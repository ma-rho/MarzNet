#!/bin/bash
# Publishes MarzNet's server, database and file rules, and indexes to the TEST project.
# It never touches the live one.
cd "$(dirname "$0")/.." || exit 1
stop() { printf '\n%s\n' "$1"; read -r -p "Press Return to close."; exit 1; }

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v npm >/dev/null; then
  if command -v brew >/dev/null; then
    echo "Installing Node, which publishing needs..."
    brew install node || stop "Node could not be installed. Send Claude a picture of this window."
  else
    open "https://nodejs.org/en/download"
    stop "Install Node from the page that just opened, then open this file again."
  fi
fi

firebase() { npx --yes firebase-tools@14 "$@"; }

echo "Preparing the server..."
npm --prefix functions install --no-fund --no-audit --omit=optional ||
  stop "The server's parts could not be downloaded. Check your connection, then try again."

echo "Checking your Google sign-in. A browser may open: use the account that owns marznet-test."
firebase login || stop "You are not signed in yet. Open this file again to retry."

echo "Publishing to marznet-test. The first time takes a few minutes."
firebase deploy --project marznet-test --only functions,firestore:rules,firestore:indexes,storage ||
  stop "Publishing did not finish. Send Claude a picture of this window."

printf '\nThe test server is published. New indexes can take a few minutes to be ready.\n'
read -r -p "Press Return to close."
