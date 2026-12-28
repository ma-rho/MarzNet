#!/bin/bash
# Gets this Mac ready, then runs MarzNet on an iPhone or a simulated one.
# Safe to run again: it skips whatever is already done.
set -u
cd "$(dirname "$0")/.." || exit 1
project="$PWD"
flutter_home="$HOME/development"

say() { printf '\n\033[1m%s\033[0m\n' "$1"; }
stop() { printf '\n%s\n' "$1"; read -r -p "Press Return to close."; exit 1; }

# macOS asks before the signing tool may use your certificate, once for each of
# the app's parts. Signing a throwaway file first settles it in one go.
allow_signing() {
  local identity sample output
  identity=$(security find-identity -v -p codesigning | grep 'Apple Development' | head -1 | awk '{print $2}')
  [ -n "$identity" ] || stop "No signing certificate found. In Xcode, check that a team is selected under Signing & Capabilities."
  cat <<'TEXT'

macOS may now ask to let "codesign" use a key in your keychain.
Type your Mac login password and click ALWAYS ALLOW, not Allow.
TEXT
  sample=$(mktemp -t marznet-signing) || stop "Could not create a test file."
  cp /usr/bin/true "$sample"
  if ! output=$(codesign --force --sign "$identity" "$sample" 2>&1); then
    echo "$output"
    echo "That was refused. Unlocking your keychain, then trying once more."
    echo "Type your Mac login password. Nothing shows as you type."
    security unlock-keychain "$HOME/Library/Keychains/login.keychain-db"
    output=$(codesign --force --sign "$identity" "$sample" 2>&1) || { echo "$output"; stop "Signing is still blocked. Send Claude a picture of this window."; }
  fi
  rm -f "$sample"
  echo "Signing works."
}

# Turns Apple's reason for refusing the app into something to do about it.
explain() {
  if grep -qiE 'explicitly trusted|invalid code signature|not trusted' "$1"; then
    echo "The app is on the iPhone, but iOS does not trust your developer account yet."
    echo "On the iPhone, open Settings > General > VPN & Device Management, tap your"
    echo "Apple Account and choose Trust. This needs an internet connection."
  elif grep -qiE 'maximum (number|allowed)|MaxAppsReached|ApplicationVerificationFailed.*limit' "$1"; then
    echo "A free Apple account can have three of its own apps on an iPhone at once."
    echo "Delete one you made earlier."
  elif grep -qiE 'developer mode' "$1"; then
    echo "Turn on Settings > Privacy & Security > Developer Mode on the iPhone, and let it restart."
  elif grep -qiE 'locked|passcode' "$1"; then
    echo "The iPhone was locked. Unlock it and keep the screen on."
  elif grep -qiE 'no space|insufficient|not enough (storage|space)' "$1"; then
    echo "The iPhone is short of space. Delete something large."
  elif grep -qiE 'not connected|disconnected|unavailable|reconnect|connection|not found|timed out|tunnel' "$1"; then
    echo "The Mac lost touch with the iPhone. Unplug the cable, plug it back in and unlock the iPhone."
  else
    echo "Apple gave this reason:"
    grep -iE 'error|reason' "$1" | head -6
  fi
}

# Installs the finished app and opens it. Trying again does not build again.
put_on_phone() {
  local device="$1" app="$2" log="$project/../iphone-install-log.txt" installed="" answer
  read -r -p "Unlock the iPhone and keep its screen on, then press Return. "
  : >"$log"
  while true; do
    if [ -z "$installed" ]; then
      echo "Installing..."
      xcrun devicectl device install app --device "$device" "$app" >"$log" 2>&1 && installed=yes
    fi
    if [ -n "$installed" ]; then
      echo "Opening MarzNet..."
      if xcrun devicectl device process launch --terminate-existing --device "$device" com.marzz.marketplace >"$log" 2>&1; then
        echo "MarzNet is open on your iPhone."
        return
      fi
    fi
    echo
    explain "$log"
    [ -z "$installed" ] || echo "The new version is installed, so you can also open it from the Home Screen."
    echo
    read -r -p "Press Return to try again, or type q to stop: " answer || answer=q
    case "$answer" in
      q|Q) stop "The details are in iphone-install-log.txt in your MarzNet folder. Tell Claude it is there." ;;
    esac
  done
}

say "1 of 4: Checking Xcode"
[ -d /Applications/Xcode.app ] || stop "Xcode is not in your Applications folder. Install it from the App Store, then run this again."
if [ "$(xcode-select -p 2>/dev/null)" != "/Applications/Xcode.app/Contents/Developer" ]; then
  echo "macOS needs your Mac password to select Xcode. Nothing shows as you type."
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer || stop "Could not select Xcode."
fi
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
  echo "Open Xcode once, accept its licence and let it finish installing."
  open -a Xcode
  read -r -p "Press Return when Xcode has finished."
  xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 || stop "Xcode is not ready yet. Finish its set-up, then run this again."
fi
xcodebuild -version

say "2 of 4: Checking Flutter"
export PATH="$PATH:$flutter_home/flutter/bin"
if ! command -v flutter >/dev/null; then
  read -r -p "Flutter is not installed. Download it to $flutter_home (about 2 GB)? [y/N] " answer
  [ "$answer" = "y" ] || [ "$answer" = "Y" ] || stop "Flutter is needed to build the app."
  mkdir -p "$flutter_home"
  arch=$([ "$(uname -m)" = "arm64" ] && echo arm64 || echo x64)
  base="https://storage.googleapis.com/flutter_infra_release/releases"
  release=$(curl -fsSL "$base/releases_macos.json" | xcrun python3 -c '
import json, sys
data = json.load(sys.stdin)
current = data["current_release"]["stable"]
for r in data["releases"]:
    if r["hash"] == current and r["channel"] == "stable" and r.get("dart_sdk_arch") == sys.argv[1]:
        print(r["archive"], r["sha256"])
        break
' "$arch") || stop "Could not look up the current Flutter version. Check your internet connection."
  [ -n "$release" ] || stop "Could not find a Flutter version for this Mac."
  archive=${release% *}
  checksum=${release#* }
  zip="$flutter_home/flutter-download.zip"
  curl -fL --progress-bar "$base/$archive" -o "$zip" || stop "The Flutter download failed. Run this again to retry."
  [ "$(shasum -a 256 "$zip" | cut -d' ' -f1)" = "$checksum" ] || stop "The Flutter download is damaged. Run this again to retry."
  echo "Unpacking..."
  unzip -oq "$zip" -d "$flutter_home" && rm -f "$zip" || stop "Could not unpack Flutter."
fi
flutter --version || stop "Flutter did not start."

say "3 of 4: Getting the app's packages"
. "$project/tool/app_settings.sh"
cd "$project" && flutter pub get || stop "Could not download the app's packages."

say "4 of 4: Choose where to run MarzNet"
echo "  1  A simulated iPhone on this Mac"
echo "  2  My own iPhone, connected by cable"
read -r -p "Type 1 or 2: " choice
if [ "$choice" = "2" ]; then
  cat <<'TEXT'

On the iPhone: tap Trust if asked, then turn on
Settings > Privacy & Security > Developer Mode and let it restart.

Xcode will open now. In it:
  1. Click Runner at the top of the left column, then Signing & Capabilities.
  2. Under Team, choose your name. If it is missing, choose Add an Account
     and sign in with your Apple Account. A free account works.
TEXT
  open ios/Runner.xcworkspace
  read -r -p "Press Return when a team is selected."
  device=$(flutter devices --machine 2>/dev/null | xcrun python3 -c '
import json, sys
text = sys.stdin.read()
for d in json.loads(text[text.index("["):]):
    if d["targetPlatform"] == "ios" and not d["emulator"]:
        print(d["id"])
        break
')
  [ -n "$device" ] || stop "No iPhone found. Check the cable, unlock the phone, then run this again."
  allow_signing
  # A build that stopped while signing leaves a half-signed app behind.
  rm -rf "$project/build/ios/Release-iphoneos/Runner.app"
  if ! flutter build ios --release ${settings[@]+"${settings[@]}"}; then
    log="$project/../iphone-build-log.txt"
    echo
    echo "That did not work. Building once more to record the exact reason..."
    flutter build ios --release ${settings[@]+"${settings[@]}"} --verbose >"$log" 2>&1
    grep -E 'errSec|error:|not allowed|no identity|unable to' "$log" | sort -u | head -15
    stop "The full details are in iphone-build-log.txt in your MarzNet folder. Tell Claude it is there."
  fi
  put_on_phone "$device" "$project/build/ios/iphoneos/Runner.app"
else
  if ! xcrun simctl list devices available | grep -q '^ *iPhone'; then
    echo "Downloading Apple's iPhone simulator. This is several GB."
    xcodebuild -downloadPlatform iOS || stop "The simulator download failed. Run this again to retry."
  fi
  udid=$(xcrun simctl list devices available | grep '^ *iPhone' | tail -1 | grep -oE '[0-9A-F]{8}-[0-9A-F-]{27}')
  [ -n "$udid" ] || stop "No simulated iPhone found. In Xcode, open Window > Devices and Simulators and add one."
  xcrun simctl boot "$udid" 2>/dev/null
  open -a Simulator
  xcrun simctl bootstatus "$udid" >/dev/null
  flutter run -d "$udid" ${settings[@]+"${settings[@]}"}
fi
read -r -p "Press Return to close."
