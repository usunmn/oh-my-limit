#!/bin/bash
# Installs the latest Oh My Limit release into /Applications:
#   curl -fsSL https://raw.githubusercontent.com/usunmn/oh-my-limit/main/scripts/install.sh | bash
# OHMYLIMIT_ZIP_URL overrides the download (any curl URL, including file://).
set -euo pipefail

URL="${OHMYLIMIT_ZIP_URL:-https://github.com/usunmn/oh-my-limit/releases/latest/download/OhMyLimit-macOS-arm64.zip}"
DEST="${OHMYLIMIT_APP:-/Applications/OhMyLimit.app}"
BUNDLE_ID="local.ohmylimit.app"
# Designated requirement of the "Oh My Limit Dev" release identity. A bare --verify accepts
# any signature, including an ad-hoc one anyone can make. release.sh reads this line.
REQUIREMENT='identifier "local.ohmylimit.app" and certificate leaf = H"7a8f35935093d09321ac81fbf23df6b80e1c2a82"'

fail() { printf 'Oh My Limit install failed: %s\n' "$1" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || fail "requires macOS."
[[ "$(uname -m)" == "arm64" ]] || fail "requires an Apple Silicon (arm64) Mac."
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
(( MAJOR >= 14 )) || fail "requires macOS 14 or later."

WORK="$(mktemp -d "${TMPDIR:-/tmp}/OhMyLimit-install.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

printf 'Downloading Oh My Limit...\n'
curl -fsSL --proto '=https,file' --retry 2 -o "$WORK/app.zip" "$URL" || fail "download failed."
/usr/bin/ditto -x -k "$WORK/app.zip" "$WORK/unpacked" || fail "could not unzip the download."
APP="$WORK/unpacked/OhMyLimit.app"
[[ -d "$APP" ]] || fail "the download has no OhMyLimit.app."
/usr/bin/codesign --verify --strict -R="$REQUIREMENT" "$APP" 2>/dev/null \
    || fail "the app is not signed by the Oh My Limit release key."

if pgrep -f "$DEST/Contents/MacOS/OhMyLimit" >/dev/null; then
    printf 'Quitting the running Oh My Limit...\n'
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 20); do
        pgrep -f "$DEST/Contents/MacOS/OhMyLimit" >/dev/null || break
        sleep 0.5
    done
fi

rm -rf "$DEST" || fail "no permission to replace $DEST."
/usr/bin/ditto "$APP" "$DEST" || fail "could not copy to $DEST."
/usr/bin/xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

printf 'Installed %s\n' "$DEST"

# The release carries its own oml; older releases do not. Replace via rename so a running
# `oml update` keeps reading its old file.
if [[ -f "$DEST/Contents/Resources/oml" ]]; then
    BIN_DIR="$HOME/.local/bin"
    mkdir -p "$BIN_DIR"
    /usr/bin/install -m 755 "$DEST/Contents/Resources/oml" "$BIN_DIR/.oml.new"
    mv -f "$BIN_DIR/.oml.new" "$BIN_DIR/oml"
    case ":$PATH:" in
        *":$BIN_DIR:"*) printf 'Update with: oml update   Remove with: oml uninstall\n' ;;
        *) printf 'To use the oml command, run: echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.zshrc\n' ;;
    esac
fi
open "$DEST"
