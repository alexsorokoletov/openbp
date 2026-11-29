#!/bin/bash
# Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
# Makes the README screenshots from the app's demo data (synthetic, not a real person).
#
#   scripts/update-screenshots.sh            # build, capture, write docs/screenshots/
#   SIM="iPhone 17 Pro" scripts/update-screenshots.sh   # simulator name or UDID (default: iPhone 17 Pro)
#
# Needs Xcode, XcodeGen and ImageMagick (brew install xcodegen imagemagick).
# Output: docs/screenshots/{home,chart,review,all}-{light,dark}.png and demo-{light,dark}.png (all 4 side by side).
# Files are replaced only when a screen changes visibly (see below), so a run with no UI change gives no git diff.
# The demo data is relative to today, so dates and counts on the screens change from day to day.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/docs/screenshots"
SIM="${SIM:-iPhone 17 Pro}"
SCREENS=(home chart review all)
WORK="$(mktemp -d -t openbp-shots)"
trap 'rm -rf "$WORK"' EXIT

for tool in xcodegen xcodebuild magick; do
  command -v "$tool" >/dev/null || { echo "missing: $tool"; exit 1; }
done

# Simulator: a UDID, or the first available device whose name contains SIM.
UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
want = sys.argv[1]
for runtime, devs in json.load(sys.stdin)["devices"].items():
    for d in devs:
        if want == d["udid"] or want in d["name"]:
            print(d["udid"]); sys.exit()
' "$SIM")"
[ -n "$UDID" ] || { echo "no available simulator named '$SIM' (set SIM=<name or UDID>)"; exit 1; }
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null

echo "build"
cd "$ROOT/ios/App"
xcodegen -q
xcodebuild -project OBloodPressure.xcodeproj -scheme OBloodPressure -destination "id=$UDID" \
  -derivedDataPath "$WORK/dd" build -quiet 2>&1 | grep -E "error:" && exit 1
APP="$WORK/dd/Build/Products/Debug-iphonesimulator/OBloodPressure.app"
BUNDLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
xcrun simctl install "$UDID" "$APP"

echo "capture on $SIM ($UDID)"
OLD_APPEARANCE="$(xcrun simctl ui "$UDID" appearance)"
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --cellularBars 4 --wifiBars 3 --operatorName ""
xcrun simctl ui "$UDID" content_size large
restore() {
  xcrun simctl status_bar "$UDID" clear || true
  xcrun simctl ui "$UDID" appearance "$OLD_APPEARANCE" || true
  rm -rf "$WORK"
}
trap restore EXIT

for mode in light dark; do
  xcrun simctl ui "$UDID" appearance "$mode"
  for scr in "${SCREENS[@]}"; do
    xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
    args=(-demo); [ "$scr" = home ] || args+=(-screen "$scr")
    xcrun simctl launch "$UDID" "$BUNDLE" "${args[@]}" >/dev/null
    sleep 4  # launch, seed, first layout and chart animation
    xcrun simctl io "$UDID" screenshot "$WORK/raw-$scr-$mode.png" >/dev/null 2>&1
  done
done
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true

echo "compose"
for mode in light dark; do
  bg=$([ "$mode" = light ] && echo '#eef1f6' || echo '#15171c')
  for scr in "${SCREENS[@]}"; do
    # 600 px wide, rounded corners like the device screen.
    magick "$WORK/raw-$scr-$mode.png" -resize 600x \
      \( +clone -alpha extract -fill black -colorize 100 -fill white -draw "roundrectangle 0,0,599,1303,70,70" \) \
      -alpha off -compose CopyOpacity -composite -strip "$WORK/$scr-$mode.png"
  done
  files=(); for scr in "${SCREENS[@]}"; do files+=("$WORK/$scr-$mode.png"); done
  magick -background "$bg" "${files[@]}" -splice 60x0 +append -gravity east -splice 60x0 \
    -gravity center -extent x1424 +repage -resize 1800x -strip "$WORK/demo-$mode.png"
done

mkdir -p "$OUT"
# Write all files when one screen changed visibly, so the collages match the single screens.
# The chart period ends at "now", so its bars move a little from minute to minute (about 0.6% of the
# pixels): a change below MIN_CHANGED_PIXELS (about 1% of a screen) does not count. FORCE=1 writes all.
changed=0
for scr in "${SCREENS[@]}"; do for mode in light dark; do
  dest="$OUT/$scr-$mode.png"
  [ -f "$dest" ] || { changed=1; continue; }
  diff="$(magick compare -metric AE -fuzz 3% "$WORK/$scr-$mode.png" "$dest" null: 2>&1 | awk '{print int($1)}' || true)"
  if [ "${diff:-0}" -ge "${MIN_CHANGED_PIXELS:-8000}" ]; then echo "$scr-$mode: $diff px changed"; changed=1; fi
done; done
if [ "$changed" = 1 ] || [ "${FORCE:-0}" = 1 ]; then
  cp "$WORK"/{home,chart,review,all,demo}-{light,dark}.png "$OUT/"
  echo "done: docs/screenshots/ updated"
else
  echo "done: no visible change, docs/screenshots/ not changed"
fi
