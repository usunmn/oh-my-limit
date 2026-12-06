#!/bin/bash
# Proves the built app ignores DYLD_INSERT_LIBRARIES and still runs. The same app re-signed
# without hardening flags must load the dylib, so a pass cannot come from a broken probe.
set -euo pipefail
APP="${1:?usage: check-hardening.sh <OhMyLimit.app>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/inject.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
__attribute__((constructor)) static void mark(void) {
    FILE *file = fopen(getenv("OML_INJECT_MARK"), "w");
    if (file) fclose(file);
}
C
xcrun clang -dynamiclib -o "$WORK/inject.dylib" "$WORK/inject.c"

# Runs the Antigravity probe with the dylib inserted. Succeeds only if the app ran it.
probe() {
    rm -f "$WORK/mark"
    OML_INJECT_MARK="$WORK/mark" DYLD_INSERT_LIBRARIES="$WORK/inject.dylib" \
        "$1/Contents/MacOS/OhMyLimit" --probe-antigravity >"$WORK/out" 2>&1 || true
    grep -q 'Antigravity\|"windows"' "$WORK/out" || { echo "FAIL: $1 did not run"; cat "$WORK/out"; exit 1; } >&2
}

/usr/bin/ditto "$APP" "$WORK/plain.app"
/usr/bin/codesign --force --sign - "$WORK/plain.app"
probe "$WORK/plain.app"
[[ -e "$WORK/mark" ]] || { echo "FAIL: control copy did not load the dylib; probe is broken" >&2; exit 1; }
probe "$APP"
[[ ! -e "$WORK/mark" ]] || { echo "FAIL: $APP loaded DYLD_INSERT_LIBRARIES" >&2; exit 1; }
/usr/bin/codesign -dv "$APP" 2>&1 | grep '^CodeDirectory'
echo "OK: $APP runs and ignores DYLD_INSERT_LIBRARIES; the control copy loaded it"
