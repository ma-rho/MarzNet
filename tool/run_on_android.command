#!/bin/bash
# Runs MarzNet on an Android phone, or on a virtual one from Android Studio.
set -u
cd "$(dirname "$0")/.." || exit 1
stop() { printf '\n%s\n' "$1"; read -r -p "Press Return to close."; exit 1; }
export PATH="$PATH:$HOME/development/flutter/bin"
command -v flutter >/dev/null || stop "Flutter is not on this Mac yet. Run \"Run on iPhone\" once first; it installs it."

sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
if [ ! -d /Applications/Android\ Studio.app ] && [ ! -d "$sdk" ]; then
  open "https://developer.android.com/studio"
  stop "Install Android Studio from the page that just opened. Open it once and let its set-up wizard finish, then run this again."
fi
[ -d "$sdk" ] || { open -a "Android Studio"; stop "Open Android Studio and let its set-up wizard finish, then run this again."; }
export ANDROID_HOME="$sdk"
adb="$sdk/platform-tools/adb"
if [ ! -d "$sdk/cmdline-tools" ]; then
  open -a "Android Studio"
  stop "In Android Studio, choose More Actions > SDK Manager > SDK Tools, tick \"Android SDK Command-line Tools\", click Apply, then run this again."
fi
if ! ls "$sdk/licenses" >/dev/null 2>&1; then
  echo "Google asks you to accept its Android licences. Read them, then type y to accept."
  flutter doctor --android-licenses
fi

phones() { "$adb" devices 2>/dev/null | awk 'NR>1 && $2=="device"{print $1}'; }
if [ -z "$(phones)" ] && "$adb" devices | grep -q unauthorized; then
  read -r -p "Unlock the phone and tap Allow under \"Allow USB debugging?\", then press Return. "
fi
if [ -z "$(phones)" ]; then
  virtual=$("$sdk/emulator/emulator" -list-avds 2>/dev/null | grep -v '^INFO' | head -1)
  if [ -z "$virtual" ]; then
    stop "No Android phone found.
  Real phone: open Settings > About phone and tap Build number seven times. Then
  turn on USB debugging in Developer options and connect the cable.
  Virtual phone: in Android Studio choose More Actions > Virtual Device Manager
  and add one.
Then run this again."
  fi
  echo "Starting the virtual phone \"$virtual\"..."
  "$sdk/emulator/emulator" -avd "$virtual" >/dev/null 2>&1 &
  "$adb" wait-for-device
  until [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; do sleep 2; done
fi
device=$(phones | head -1)
[ -n "$device" ] || stop "The phone did not connect. Unplug it, plug it in again, then run this again."

. tool/app_settings.sh
flutter pub get || stop "Could not download the app's packages."
echo
echo "Building. The first time takes several minutes."
if ! flutter run --debug -d "$device" ${settings[@]+"${settings[@]}"}; then
  stop "That did not work. Send Claude a picture of this window."
fi
read -r -p "Press Return to close."
