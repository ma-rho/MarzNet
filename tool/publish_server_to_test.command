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
