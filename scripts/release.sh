#!/usr/bin/env bash
# Release pipeline: build → sign → notarize → package → appcast → GitHub Release.
#
#   ./scripts/release.sh <version>        e.g. ./scripts/release.sh 0.2.0
#   NOTARIZE=0 ./scripts/release.sh <version>   signed but not notarized: without an Apple
#       Developer Program membership notarytool is refused, and first launch then needs
#       System Settings → Privacy & Security → Open Anyway (the site explains it).
#
# One-time setup is documented in RELEASING.md. Requires: xcodegen, gh (authed), create-dmg,
# a "Developer ID Application" certificate in the login keychain, and a notarytool
# keychain profile (default name "yapper-notary", override with NOTARY_PROFILE).
set -euo pipefail

cd "$(dirname "$0")/.."
source scripts/release-lib.sh

VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "usage: $0 <semver>   e.g. $0 0.2.0" >&2
    exit 1
fi

NOTARY_PROFILE="${NOTARY_PROFILE:-yapper-notary}"
NOTARIZE="${NOTARIZE:-1}"
SPARKLE_VERSION="2.11.0"
OUT="build/release"
APP="$OUT/export/Yapper.app"
DMG="$OUT/Yapper.dmg"

# --- Preflight ---------------------------------------------------------------
require_release_branch || exit 1
require_new_version "$VERSION" || exit 1
for tool in xcodegen gh xcrun create-dmg; do
    command -v "$tool" >/dev/null || { echo "error: $tool not found" >&2; exit 1; }
done
if ! security find-identity -v -p codesigning | grep -q "Developer ID Application"; then
    echo "error: no 'Developer ID Application' certificate in the keychain." >&2
    echo "Create one in Xcode → Settings → Accounts → Manage Certificates." >&2
    exit 1
fi
if grep -q "<sparkle:shortVersionString>$VERSION<" site/appcast.xml; then
    echo "error: $VERSION is already in site/appcast.xml" >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "warning: working tree is not clean — the release commit only includes" >&2
    echo "project.yml and site/appcast.xml, but review before publishing." >&2
fi

# Repo slug from origin, so this script has no hardcoded owner.
REPO=$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')
MIN_OS=$(sed -n 's/^ *macOS: "\(.*\)"/\1/p' project.yml | head -1)

# Sparkle CLI tools (sign_update) — downloaded once, cached outside the repo.
SPARKLE_DIR="${SPARKLE_TOOLS_DIR:-$HOME/Library/Caches/YapperRelease/Sparkle-$SPARKLE_VERSION}"
if [[ ! -x "$SPARKLE_DIR/bin/sign_update" ]]; then
    echo "==> Fetching Sparkle $SPARKLE_VERSION tools"
    mkdir -p "$SPARKLE_DIR"
    curl -fL "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz" \
        | tar -xJ -C "$SPARKLE_DIR"
fi

# --- Version bump ------------------------------------------------------------
CUR_BUILD=$(sed -n 's/.*CURRENT_PROJECT_VERSION: "\([0-9]*\)".*/\1/p' project.yml)
BUILD=$((CUR_BUILD + 1))
echo "==> Version $VERSION (build $BUILD)"
sed -i '' "s/MARKETING_VERSION: \"[^\"]*\"/MARKETING_VERSION: \"$VERSION\"/" project.yml
sed -i '' "s/CURRENT_PROJECT_VERSION: \"$CUR_BUILD\"/CURRENT_PROJECT_VERSION: \"$BUILD\"/" project.yml
# Keep the landing page's version pill honest too.
sed -i '' -E "s#(<b>version</b>)[0-9]+\.[0-9]+\.[0-9]+#\1$VERSION#" site/index.html
xcodegen generate

# --- Build & export ----------------------------------------------------------
echo "==> Archiving"
rm -rf "$OUT"
mkdir -p "$OUT"
xcodebuild -project Yapper.xcodeproj -scheme Yapper -configuration Release \
    -archivePath "$OUT/Yapper.xcarchive" archive -quiet

cat > "$OUT/ExportOptions.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>destination</key><string>export</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLIST

echo "==> Exporting with Developer ID signing"
xcodebuild -exportArchive -archivePath "$OUT/Yapper.xcarchive" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT/export" -quiet

# The licenses of everything Yapper ships must travel with it.
BUILD_DIR=$(xcodebuild -project Yapper.xcodeproj -scheme Yapper -configuration Release \
    -showBuildSettings 2>/dev/null | sed -n 's/^ *BUILD_DIR = //p' | head -1)
scripts/check-credits.sh "$APP" "${BUILD_DIR%/Build/*}/SourcePackages"

# --- Notarize the app, then the DMG ------------------------------------------
notarize() { # <file>
    local result
    echo "==> Notarizing $(basename "$1") (this can take a few minutes)"
    result=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
    echo "$result"
    if ! grep -q "status: Accepted" <<< "$result"; then
        echo "error: notarization failed — fetch details with:" >&2
        echo "  xcrun notarytool log <submission-id> --keychain-profile $NOTARY_PROFILE" >&2
        exit 1
    fi
}

ditto -c -k --keepParent "$APP" "$OUT/Yapper.zip"
if [[ "$NOTARIZE" == 1 ]]; then
    notarize "$OUT/Yapper.zip"
    xcrun stapler staple "$APP"
else
    echo "==> Skipping notarization (NOTARIZE=0): signed with Developer ID only"
fi

echo "==> Building DMG"
scripts/make-dmg.sh "$APP" "$DMG"
codesign --force --sign "Developer ID Application" "$DMG"
if [[ "$NOTARIZE" == 1 ]]; then
    notarize "$DMG"
    xcrun stapler staple "$DMG"
fi

# --- Sparkle signature + appcast entry ---------------------------------------
echo "==> Signing update for Sparkle"
SIGN_OUT=$("$SPARKLE_DIR/bin/sign_update" "$DMG")
ED_SIG=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<< "$SIGN_OUT")
ED_LEN=$(sed -n 's/.*length="\([^"]*\)".*/\1/p' <<< "$SIGN_OUT")
[[ -n "$ED_SIG" && -n "$ED_LEN" ]] || { echo "error: could not parse sign_update output: $SIGN_OUT" >&2; exit 1; }

add_appcast_entry "$VERSION" "$BUILD" "$MIN_OS" "$ED_SIG" "$ED_LEN" "$REPO"
echo "==> Appcast entry added to site/appcast.xml"

# --- Publish -----------------------------------------------------------------
echo
echo "Ready to publish Yapper $VERSION:"
if [[ "$NOTARIZE" == 1 ]]; then echo "  - $DMG (notarized + stapled)"; else echo "  - $DMG (signed, NOT notarized)"; fi
echo "  - version bump in project.yml, new entry in site/appcast.xml"
echo
# One command, so the order (download first, announcement last) can't be got wrong by hand.
FINISH="bash -c 'source scripts/release-lib.sh && publish_release $VERSION $DMG'"
read -r -p "Commit, push, and create the GitHub release now? [y/N] " reply
if [[ "$reply" =~ ^[Yy]$ ]]; then
    if ! publish_release "$VERSION" "$DMG"; then
        echo "Fix that, then finish with:" >&2
        echo "  $FINISH" >&2
        exit 1
    fi
else
    echo "Not published. When ready, run:"
    echo "  $FINISH"
fi
