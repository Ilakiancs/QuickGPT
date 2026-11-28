#!/usr/bin/env bash
# Builds QuickGPT.app for one CPU architecture.
#
#   scripts/build-app.sh <arm64|x86_64> <output-dir> [version]
#
# Produces <output-dir>/QuickGPT.app. With a version, the bundle's CFBundleShortVersionString is
# checked against it so a release can never ship with a mismatched Info.plist.
# Used by `make build`, `make release` and the GitHub release workflow, so there's one recipe.
set -euo pipefail

ARCH="${1:?usage: build-app.sh <arm64|x86_64> <output-dir> [version]}"
OUT="${2:?usage: build-app.sh <arm64|x86_64> <output-dir> [version]}"
VERSION="${3:-}"
APP_NAME=QuickGPT

case "$ARCH" in
  arm64|x86_64) ;;
  *) echo "error: unsupported arch '$ARCH' (use arm64 or x86_64)" >&2; exit 1 ;;
esac

cd "$(dirname "$0")/.."

PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
if [[ -n "$VERSION" && "$VERSION" != "$PLIST_VERSION" ]]; then
  echo "error: version $VERSION doesn't match Resources/Info.plist ($PLIST_VERSION); bump the plist first" >&2
  exit 1
fi

echo "==> Building $APP_NAME $PLIST_VERSION for $ARCH"
# xcodebuild rather than `swift build`: its generated Bundle.module accessor finds resource bundles
# in Contents/Resources. SwiftPM's only looks at the app root, and codesign refuses to seal anything
# there, which left releases with a broken signature that Gatekeeper reports as "damaged".
DERIVED=.build/xcode
xcodebuild build -quiet \
  -scheme "$APP_NAME" -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO
BIN_DIR="$DERIVED/Build/Products/Release"

APP="$OUT/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Package resource bundles (KeyboardShortcuts' strings, Defaults' privacy manifest). Without the
# KeyboardShortcuts one, the Shortcuts settings tab crashes.
cp -R "$BIN_DIR"/*.bundle "$APP/Contents/Resources/"

ACTUAL=$(lipo -archs "$APP/Contents/MacOS/$APP_NAME")
if [[ "$ACTUAL" != "$ARCH" ]]; then
  echo "error: built binary is '$ACTUAL', expected '$ARCH'" >&2
  exit 1
fi

# Ad-hoc sign the finished bundle so its resources are sealed (not notarized; no Developer ID yet).
# Must be the last step: any change to the bundle afterwards invalidates the signature.
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --deep "$APP"
echo "==> $APP ($ACTUAL, signed)"
