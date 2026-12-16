#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
xcrun swift build -c release
BIN="$(xcrun swift build -c release --show-bin-path)"
APP="$ROOT/dist/OhMyLimit.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/OhMyLimit" "$APP/Contents/MacOS/OhMyLimit"
cp -R "$BIN/CodexBar_CodexBarCore.bundle" "$APP/Contents/Resources/"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/ThirdPartyNotices.md" "$APP/Contents/Resources/ThirdPartyNotices.md"
# Include license texts for SwiftPM libraries linked through CodexBarCore.
for dependency in SweetCookieKit swift-crypto swift-asn1 swift-log; do
    for license in "$ROOT/.build/checkouts/$dependency"/LICENSE*; do
        [[ -f "$license" ]] || continue
        printf '\n# %s\n\n' "$dependency" >> "$APP/Contents/Resources/ThirdPartyNotices.md"
        cat "$license" >> "$APP/Contents/Resources/ThirdPartyNotices.md"
    done
done
install -m 755 "$ROOT/scripts/oml" "$APP/Contents/Resources/oml"
ICONSET="$ROOT/.build/AppIcon.iconset"
mkdir -p "$ICONSET"
xcrun swift "$ROOT/scripts/generate-icon.swift" "$ICONSET"
xcrun iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
# Signs with the "Oh My Limit Dev" identity when present, else ad-hoc. Without an Apple
# Team ID the login keychain binds each item to the build's cdhash, so either way a new
# build asks once per item; only Developer ID signing (teamid partition) avoids that.
# Without -v so an untrusted self-signed identity still counts; find-identity
# only lists certificates whose private key is present. Sign by SHA-1 hash so
# duplicate certificates with the same name do not make codesign ambiguous.
IDENTITY="$(security find-identity -p codesigning 2>/dev/null \
    | awk -v name='"Oh My Limit Dev"' 'index($0, name) && $2 ~ /^[0-9A-F]{40}$/ { print $2; exit }' \
    || true)"
IDENTITY="${IDENTITY:--}"
# Keeps other processes from loading code into the binary the Keychain items trust.
# runtime alone lets DYLD_INSERT_LIBRARIES through when SIP is off; restrict makes dyld
# ignore DYLD_* variables regardless, and library-validation refuses non-system dylibs.
/usr/bin/codesign --force --options runtime,restrict,library-validation --sign "$IDENTITY" "$APP"
printf 'Built %s\n' "$APP"
