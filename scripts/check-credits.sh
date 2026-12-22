#!/usr/bin/env bash
# Checks that a built Yapper.app carries the licenses its parts require.
#
#   ./scripts/check-credits.sh <Yapper.app> <SourcePackages folder of that build>
#
# Fails when Credits.txt is missing or stale, when a package brings license text that isn't in
# it (a new or updated dependency), or when the GPL word list Yapper leaves out is back.
# release.sh runs it before packaging. To fix a failure, add the text to
# Yapper/Resources/Credits.txt and the component to THIRD_PARTY_NOTICES.md.
set -euo pipefail

[[ $# -eq 2 ]] || { echo "usage: $0 <Yapper.app> <SourcePackages>" >&2; exit 2; }
APP="$1"
PACKAGES="$2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/Yapper/Resources/Credits.txt"
SHIPPED="$APP/Contents/Resources/Credits.txt"
# Resolved by other packages but not built into the app.
NOT_SHIPPED=" swift-argument-parser swift-asn1 "

fail() { echo "error: $*" >&2; FAILED=1; }
FAILED=0
# One line per line of text, spacing ignored, blank lines and the empty Apache template dropped.
lines() { tr -d '\r' < "$1" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | grep -vE '^$|^Copyright \[yyyy\]' || true; }

[[ -d "$PACKAGES/checkouts" ]] || { echo "error: no checkouts in $PACKAGES" >&2; exit 2; }
[[ -f "$SHIPPED" ]] || { echo "error: $SHIPPED is missing" >&2; exit 1; }
cmp -s "$SOURCE" "$SHIPPED" || fail "the app's Credits.txt differs from Yapper/Resources/Credits.txt"

CREDITS=$(mktemp)
trap 'rm -f "$CREDITS"' EXIT
lines "$SHIPPED" > "$CREDITS"

require_text() { # <name> <license file>
    local missing
    missing=$(lines "$2" | grep -Fxv -f "$CREDITS" || true)
    [[ -z "$missing" ]] || fail "$1: text missing from Credits.txt, starting: $(head -1 <<< "$missing")"
}

require_text Yapper "$ROOT/LICENSE"
require_text mediaremote-adapter "$ROOT/Vendor/MediaRemoteAdapter/LICENSE"
for dir in "$PACKAGES"/checkouts/*/; do
    name=$(basename "$dir")
    [[ "$NOT_SHIPPED" == *" $name "* ]] && continue
    grep -qi -- "$name" "$CREDITS" || fail "$name isn't credited in Credits.txt"
    found=0
    for file in "$dir"LICENSE* "$dir"NOTICE*; do
        [[ -f "$file" ]] || continue
        found=1
        require_text "$name" "$file"
    done
    [[ $found == 1 ]] || fail "$name has no license file; check its terms by hand"
done

gpl=$(find "$APP" -iname '*luxtts*' -print -quit)
[[ -z "$gpl" ]] || fail "GPL-3.0 data is in the app: $gpl (see the FluidAudio traits in project.yml)"

[[ $FAILED == 0 ]] || exit 1
echo "Credits OK: every shipped package's license text is in the app."
