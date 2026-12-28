# Used by the run files. Turns on what this Mac has keys for.
settings=()
# Written by "Save Google Maps keys to test". Git ignores both.
if grep -q '^MAPS_API_KEY=AIza' android/secrets.properties 2>/dev/null &&
  grep -q '^MAPS_API_KEY=AIza' ios/Flutter/Maps.xcconfig 2>/dev/null; then
  settings+=(--dart-define=MAPS=true)
fi
# Written by "Turn on Apple Pay and alerts", for Apple's paid members.
apple_merchant="$(sed -n 's/^APPLE_MERCHANT_ID *= *//p' ios/Flutter/Member.xcconfig 2>/dev/null)"
if [ -n "$apple_merchant" ]; then
  settings+=("--dart-define=APPLE_MERCHANT_ID=$apple_merchant")
fi
