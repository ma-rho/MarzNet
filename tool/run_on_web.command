#!/bin/bash
# Runs MarzNet in a browser, on this Mac only.
set -u
cd "$(dirname "$0")/.." || exit 1
stop() { printf '\n%s\n' "$1"; read -r -p "Press Return to close."; exit 1; }
export PATH="$PATH:$HOME/development/flutter/bin"
command -v flutter >/dev/null || stop "Flutter is not on this Mac yet. Run \"Run on iPhone\" once first; it installs it."
flutter pub get || stop "Could not download the app's packages."
echo
echo "Building. The browser opens when it is ready. Close this window to stop."
if [ -d "/Applications/Google Chrome.app" ]; then
  flutter run -d chrome --web-port 8787 --release || stop "That did not work. Send Claude a picture of this window."
else
  (until curl -s -o /dev/null http://localhost:8787; do sleep 2; done; open http://localhost:8787) &
  flutter run -d web-server --web-port 8787 --release || stop "That did not work. Send Claude a picture of this window."
fi
