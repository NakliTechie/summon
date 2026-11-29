#!/usr/bin/env bash
# Build Summon.app from the SPM summon-app product: ad-hoc signed by default,
# Developer ID signed when SUMMON_SIGN_IDENTITY is set (`make release` sets it).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
OUT_DIR="${SUMMON_APP_OUT:-$ROOT/dist}"
APP="$OUT_DIR/Summon.app"
BIN_NAME="summon-app"

# The build replaces $APP, so refuse an output folder that holds an installed copy.
case "$OUT_DIR" in
  ""|"/"|"/Applications"|"/Applications/"|"$HOME/Applications"|"$HOME/Applications/")
    echo "build-app: refused SUMMON_APP_OUT=$OUT_DIR (would replace an installed app)" >&2
    exit 1
    ;;
esac

echo "build-app: swift build -c release"
swift build -c release --product summon-app

BIN="$(swift build -c release --show-bin-path)/$BIN_NAME"
test -x "$BIN"

# Only ever delete a Summon.app this script builds.
case "$APP" in
  */Summon.app) rm -rf -- "$APP" ;;
  *) echo "build-app: refused cleanup of unexpected path: $APP" >&2; exit 1 ;;
esac
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Stamp version only on the app copy — never mutate the source-controlled plist
PLIST_SRC="$ROOT/packaging/macos/Info.plist"
PLIST_DST="$APP/Contents/Info.plist"
cp "$PLIST_SRC" "$PLIST_DST"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST_DST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$PLIST_DST"

cp "$BIN" "$APP/Contents/MacOS/$BIN_NAME"
chmod +x "$APP/Contents/MacOS/$BIN_NAME"

# Bundle the app icon (sigil mark, sourced from assets/brand/sigil).
# CFBundleIconFile=Summon in Info.plist resolves to Contents/Resources/Summon.icns.
ICNS_SRC="$ROOT/assets/brand/sigil/Summon.icns"
if [ -f "$ICNS_SRC" ]; then
	cp "$ICNS_SRC" "$APP/Contents/Resources/Summon.icns"
	echo "build-app: bundled icon $ICNS_SRC"
else
	echo "build-app: WARNING missing $ICNS_SRC — icon not bundled" >&2
fi

# Bundle the opt-in SearXNG assets (ready-to-go; nothing runs until the user opts in).
SEARXNG_SRC="$ROOT/packaging/searxng"
if [ -d "$SEARXNG_SRC" ]; then
	mkdir -p "$APP/Contents/Resources/searxng"
	cp "$SEARXNG_SRC/settings.yml" \
		"$SEARXNG_SRC/searxng-up.sh" "$SEARXNG_SRC/searxng-down.sh" \
		"$SEARXNG_SRC/README.md" "$APP/Contents/Resources/searxng/"
	chmod +x "$APP/Contents/Resources/searxng/"*.sh
	echo "build-app: bundled SearXNG opt-in assets"
fi

# Signing identity. Default ad-hoc ("-") for dev and test builds. `make release`
# sets SUMMON_SIGN_IDENTITY to the Developer ID, which signs with the hardened
# runtime and a secure timestamp (both required for notarization). A Developer ID
# signature keeps one designated requirement across versions, so Accessibility and
# microphone grants survive an upgrade; ad-hoc signatures change on every build.
IDENTITY="${SUMMON_SIGN_IDENTITY:--}"
ENTITLEMENTS="$ROOT/packaging/macos/Summon.entitlements"
if [ "$IDENTITY" = "-" ]; then
	codesign --force --sign - --entitlements "$ENTITLEMENTS" "$APP"
else
	codesign --force --timestamp --options runtime --entitlements "$ENTITLEMENTS" \
		--sign "$IDENTITY" "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"

echo "build-app: wrote $APP"
if [ "$IDENTITY" = "-" ]; then
	echo "build-app: version $VERSION (ad-hoc signed)"
else
	echo "build-app: version $VERSION (signed: $IDENTITY)"
fi
