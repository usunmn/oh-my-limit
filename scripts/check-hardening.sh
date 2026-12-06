#!/bin/bash
# Proves the built app ignores DYLD_INSERT_LIBRARIES. The same app re-signed without the
# hardened runtime must load the dylib, so a pass cannot come from a broken probe.
set -euo pipefail
APP="${1:?usage: check-hardening.sh <OhMyLimit.app>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

/usr/bin/codesign -dv "$APP" 2>&1 | grep -q '^CodeDirectory .*flags=.*runtime' \
    || { echo "FAIL: no hardened runtime flag" >&2; exit 1; }

cat > "$WORK/inject.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
__attribute__((constructor)) static void mark(void) {
    FILE *file = fopen(getenv("OML_INJECT_MARK"), "w");
    if (file) fclose(file);
}
C
xcrun clang -dynamiclib -o "$WORK/inject.dylib" "$WORK/inject.c"

injected() {
    rm -f "$WORK/mark"
    OML_INJECT_MARK="$WORK/mark" DYLD_INSERT_LIBRARIES="$WORK/inject.dylib" \
        "$1/Contents/MacOS/OhMyLimit" --probe-antigravity >/dev/null 2>&1 || true
    [[ -e "$WORK/mark" ]]
}

/usr/bin/ditto "$APP" "$WORK/plain.app"
/usr/bin/codesign --force --sign - "$WORK/plain.app"
injected "$WORK/plain.app" || { echo "FAIL: control copy did not load the dylib; probe is broken" >&2; exit 1; }
if injected "$APP"; then echo "FAIL: hardened app loaded DYLD_INSERT_LIBRARIES" >&2; exit 1; fi
echo "OK: hardened runtime blocks DYLD_INSERT_LIBRARIES (control copy loaded it)"
