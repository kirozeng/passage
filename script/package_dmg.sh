#!/bin/bash
set -euo pipefail

BRIDGE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$BRIDGE_ROOT/dist/Passage.app"
DMG="$BRIDGE_ROOT/dist/Passage.dmg"

if [[ ! -f "$BRIDGE_ROOT/VERSION" ]]; then
  echo "error: VERSION is missing" >&2
  exit 2
fi
APP_VERSION="$(tr -d '[:space:]' < "$BRIDGE_ROOT/VERSION")"
if [[ ! "$APP_VERSION" =~ ^[0-9]+(\.[0-9]+)?([.-].*)?$ ]]; then
  echo "error: VERSION must start with numeric major and minor components" >&2
  exit 2
fi

# Always rebuild the bundle so the disk image is made from the current source.
bash "$BRIDGE_ROOT/script/build_and_run.sh" --build-only

[[ -d "$APP" ]] || { echo "error: Passage.app was not built" >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$APP"

EXECUTABLE="$APP/Contents/MacOS/MusicBridgeApp"
[[ -x "$EXECUTABLE" ]] || { echo "error: app executable is missing" >&2; exit 1; }
ARCHITECTURE="$(/usr/bin/file -b "$EXECUTABLE")"
case "$ARCHITECTURE" in
  *arm64*|*x86_64*) ;;
  *) echo "error: unsupported app architecture: $ARCHITECTURE" >&2; exit 1 ;;
esac

MINIMUM_SYSTEM="$(/usr/bin/plutil -extract LSMinimumSystemVersion raw -o - "$APP/Contents/Info.plist")"
[[ "$MINIMUM_SYSTEM" == "14.0" ]] || {
  echo "error: expected LSMinimumSystemVersion 14.0, got $MINIMUM_SYSTEM" >&2
  exit 1
}

STAGING="$(mktemp -d "${TMPDIR:-/tmp/}PassageDMG.XXXXXX")"
MOUNT_POINT="$(mktemp -d "${TMPDIR:-/tmp/}PassageDMGMount.XXXXXX")"
DEVICE=""
cleanup() {
  if [[ -n "$DEVICE" ]]; then
    /usr/bin/hdiutil detach "$DEVICE" -quiet || true
  fi
  rm -rf "$STAGING" "$MOUNT_POINT"
}
trap cleanup EXIT

cp -R "$APP" "$STAGING/Passage.app"
ln -s /Applications "$STAGING/Applications"
mkdir -p "$(dirname "$DMG")"
rm -f "$DMG"
/usr/bin/hdiutil create \
  -volname "Passage $APP_VERSION" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG"

ATTACH_OUTPUT="$(/usr/bin/hdiutil attach "$DMG" -readonly -nobrowse -mountpoint "$MOUNT_POINT")"
DEVICE="$(printf '%s\n' "$ATTACH_OUTPUT" | awk '/^\/dev\// {print $1; exit}')"
[[ -x "$MOUNT_POINT/Passage.app/Contents/MacOS/MusicBridgeApp" ]] || {
  echo "error: DMG does not contain a runnable Passage.app" >&2
  exit 1
}
/usr/bin/codesign --verify --deep --strict "$MOUNT_POINT/Passage.app"
/usr/bin/hdiutil imageinfo "$DMG" | grep -q 'Format:.*UDZO'

echo "Created $DMG"
echo "Version: $APP_VERSION"
echo "Architecture: $ARCHITECTURE"
echo "Minimum macOS: $MINIMUM_SYSTEM"
echo "Signature: ad-hoc (not notarized)"
