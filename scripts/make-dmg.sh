#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:-$root/.build/derived/Build/Products/Release/Fader.app}"
outdir="$root/dist"
background="$outdir/background.png"
identity="${SIGN_IDENTITY:-Apple Development: basti-unterwegs@mallach.de (3866H775P5)}"

if [[ ! -d "$app" ]]; then
  echo "App fehlt: $app" >&2
  echo "Zuerst den Release-Build starten." >&2
  exit 1
fi

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
mkdir -p "$outdir"
swift "$root/scripts/make-dmg-background.swift" "$background"

if ! security find-identity -v -p codesigning | grep -F "$identity" >/dev/null; then
  identity="-"
fi

detach_volume() {
  local mount="$1"
  if [[ -d "$mount" ]]; then
    hdiutil detach "$mount" -force >/dev/null 2>&1 || true
  fi
}

make_dmg() {
  local arch="$1"
  local label="$2"
  local work staging mount device rw final
  work="$(mktemp -d)"
  staging="$work/src"
  mkdir -p "$staging"
  mount="/Volumes/Fader"
  rw="$work/Fader-rw.dmg"
  final="$outdir/Fader-${version}-${label}.dmg"

  detach_volume "$mount"
  ditto "$app" "$staging/Fader.app"
  if [[ "$arch" != "universal" ]]; then
    lipo "$staging/Fader.app/Contents/MacOS/Fader" -thin "$arch" -output "$staging/Fader.app/Contents/MacOS/Fader"
    if [[ -f "$staging/Fader.app/Contents/Resources/FaderCable" ]]; then
      lipo "$staging/Fader.app/Contents/Resources/FaderCable" -thin "$arch" -output "$staging/Fader.app/Contents/Resources/FaderCable"
    fi
  fi
  codesign --force --deep --sign "$identity" "$staging/Fader.app"
  ln -s /Applications "$staging/Programme"

  hdiutil create -volname "Fader" -srcfolder "$staging" -ov -format UDRW -fs HFS+ "$rw" >/dev/null
  device="$(hdiutil attach -readwrite -noverify -noautoopen "$rw" | awk '/\/Volumes\/Fader$/ { print $1; exit }')"
  mkdir -p "$mount/.background"
  cp "$background" "$mount/.background/background.png"
  chflags hidden "$mount/.background" || true

  osascript <<'EOF' || echo "Finder-Layout übersprungen." >&2
tell application "Finder"
  tell disk "Fader"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {120, 80, 800, 500}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set background picture of viewOptions to file ".background:background.png"
    set position of item "Fader.app" of container window to {160, 190}
    set position of item "Programme" of container window to {500, 190}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF

  sync
  hdiutil detach "$device" >/dev/null
  rm -f "$final"
  hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -o "$final" >/dev/null
  rm -rf "$work"
  echo "$final"
}

make_dmg arm64 arm64
make_dmg x86_64 intel
