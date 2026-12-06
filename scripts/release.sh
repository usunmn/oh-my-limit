#!/bin/bash
# Builds the app and publishes it as GitHub release v<CFBundleShortVersionString>.
# The zip name has no version so install.sh can use releases/latest/download.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
"$ROOT/scripts/build-app.sh"
APP="$ROOT/dist/OhMyLimit.app"
# Refuse builds that install.sh would reject or that lack the hardened runtime.
REQUIREMENT="$(sed -n "s/^REQUIREMENT='\(.*\)'\$/\1/p" "$ROOT/scripts/install.sh")"
[[ -n "$REQUIREMENT" ]] || { echo "install.sh has no REQUIREMENT line" >&2; exit 1; }
/usr/bin/codesign --verify --strict -R="$REQUIREMENT" "$APP" \
    || { echo "Not signed by the release identity; install.sh would reject it" >&2; exit 1; }
/usr/bin/codesign -dv "$APP" 2>&1 | grep -q '^CodeDirectory .*flags=.*runtime' \
    || { echo "Hardened runtime is missing" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ARCH="$(/usr/bin/lipo -archs "$APP/Contents/MacOS/OhMyLimit")"
ZIP="$ROOT/dist/OhMyLimit-macOS-$ARCH.zip"
rm -f "$ZIP"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"
TAG="v$VERSION"
if gh release view "$TAG" >/dev/null 2>&1; then
    gh release upload "$TAG" "$ZIP" --clobber
else
    gh release create "$TAG" "$ZIP" --title "Oh My Limit $VERSION" --generate-notes
fi
printf 'Published %s\n' "$TAG"
