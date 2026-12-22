#!/usr/bin/env bash
# Tests the release order and the branch check. Publishes nothing: everything runs in a temp
# folder against a throwaway "GitHub" (a bare repo), with stand-ins for gh and curl.
#
#   ./scripts/test-release.sh
set -uo pipefail

SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 RELEASE_RETRY_DELAY=0
git config --file "$TMP/gitconfig" user.name Test
git config --file "$TMP/gitconfig" user.email test@example.invalid
git config --file "$TMP/gitconfig" init.defaultBranch main

mkdir "$TMP/bin"
# gh: a release holds the DMG it was given. GH_FAIL=1 refuses to make one. A .draft file is a draft.
cat > "$TMP/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$1 $2" in
    "release view")
        if [[ -f "$STATE/$3.draft" ]]; then echo true; elif [[ -f "$STATE/$3.dmg" ]]; then echo false; else exit 1; fi ;;
    "release create")
        [[ "${GH_FAIL:-0}" == 1 ]] && exit 1
        git --git-dir="$STATE/origin.git" rev-parse --verify -q "refs/tags/$3" >/dev/null || exit 1
        git --git-dir="$STATE/origin.git" show main:site/appcast.xml > "$STATE/feed-at-create"
        cp "$4" "$STATE/$3.dmg" ;;
    *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
SH
# curl: serves the release's DMG. CURL_BAD=1 serves something else.
cat > "$TMP/bin/curl" <<'SH'
#!/usr/bin/env bash
out="$3"; tag=$(basename "$(dirname "$4")")
git --git-dir="$STATE/origin.git" show main:site/appcast.xml > "$STATE/feed-at-check"
[[ "${CURL_BAD:-0}" == 1 ]] && { echo wrong > "$out"; exit 0; }
cp "$STATE/$tag.dmg" "$out"
SH
# Reaching any of these from release.sh would mean the branch check let a build start.
for tool in xcodebuild xcodegen xcrun security create-dmg; do
    printf '#!/bin/sh\necho "%s ran" >> "$STATE/built"\nexit 1\n' "$tool" > "$TMP/bin/$tool"
done
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"

FAILED=0
check() { # <what> <command...>
    local what="$1"; shift
    if "$@"; then echo "  ok    $what"; else echo "  FAIL  $what"; FAILED=1; fi
}
not() { ! "$@"; }
announced() { git --git-dir="$STATE/origin.git" show main:site/appcast.xml | grep -q "String>9.9.9<"; }

empty_feed() {
    printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>' \
        '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">' \
        '    <channel>' '        <title>Yapper</title>' '        <language>en</language>' '    </channel>' '</rss>'
}
setup() { # <name>
    echo "$1"
    export STATE="$TMP/$1"
    mkdir -p "$STATE/work/site" "$STATE/work/scripts"
    git init -q --bare "$STATE/origin.git"
    cd "$STATE/work" || exit 1
    git init -q
    git remote add origin "$STATE/origin.git"
    cp "$SCRIPTS/release.sh" "$SCRIPTS/release-lib.sh" scripts/
    echo "version: old" > project.yml; empty_feed > site/appcast.xml; echo site > site/index.html
    git add -A; git commit -qm start; git push -q origin main
}
built() { # what release.sh leaves behind just before it publishes
    echo "version: 9.9.9" > project.yml
    bash -c 'source scripts/release-lib.sh && add_appcast_entry 9.9.9 42 14.0 SIG 7 example/app'
    echo "the dmg" > "$STATE/Yapper.dmg"
}
publish() { bash -c "source scripts/release-lib.sh && publish_release 9.9.9 '$STATE/Yapper.dmg'" > "$STATE/log" 2>&1; }
release() { ./scripts/release.sh 9.9.9 > "$STATE/log" 2>&1 < /dev/null; }

setup order
built; echo private > notes.txt; git add notes.txt
check "publishes" publish
check "feed was silent while the release was made" not grep -q 9.9.9 "$STATE/feed-at-create"
check "feed was silent while the download was checked" not grep -q 9.9.9 "$STATE/feed-at-check"
check "feed announces it at the end" announced
check "other staged files stay out of the release commit" not git cat-file -e HEAD:notes.txt 2>/dev/null

setup empty-feed
built
check "the entry goes into a feed with none" python3 - <<'PY'
import sys, xml.etree.ElementTree as ET
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
items = ET.parse("site/appcast.xml").getroot().findall("channel/item")
ok = len(items) == 1 and items[0].find(ns + "version").text == "42" and items[0].find("enclosure").get("url") \
    == "https://github.com/example/app/releases/download/v9.9.9/Yapper.dmg"
sys.exit(not ok)
PY

setup older-drafts   # earlier versions pulled back to drafts, their tags still there
for v in v0.2.0 v0.3.0; do git tag "$v"; git push -q origin "$v"; touch "$STATE/$v.draft"; done
release
check "a new version gets past the checks" test -f "$STATE/built"
rm -f "$STATE/built"
check "a drafted version can't be reused" not bash -c "./scripts/release.sh 0.3.0 > '$STATE/log' 2>&1 < /dev/null"
check "says why" grep -q "already on GitHub" "$STATE/log"
check "before building" not test -f "$STATE/built"
built
check "a new version publishes" publish
check "then announces" announced
check "the drafts stay drafts" test -f "$STATE/v0.2.0.draft" -a -f "$STATE/v0.3.0.draft"

setup stuck-draft
built; touch "$STATE/v9.9.9.draft"
check "stops" not publish
check "says why" grep -q "only as a draft" "$STATE/log"
check "announces nothing" not announced

setup release-fails
built
check "stops" not env GH_FAIL=1 bash -c "source scripts/release-lib.sh && publish_release 9.9.9 '$STATE/Yapper.dmg'" 2>/dev/null
check "announces nothing" not announced
check "running it again finishes" publish
check "then announces" announced

setup wrong-download
built
export CURL_BAD=1
check "stops" not publish
check "announces nothing" not announced
unset CURL_BAD

setup main-moved
git clone -q "$STATE/origin.git" "$STATE/other"
(cd "$STATE/other" && echo x > x && git add x && git commit -qm other && git push -q origin main)
built
check "stops" not publish
check "makes no release" not test -f "$STATE/v9.9.9.dmg"
check "pushes no tag" not git --git-dir="$STATE/origin.git" show-ref -q refs/tags/v9.9.9

setup wrong-branch
git switch -qc feature
check "release.sh refuses" not release
check "says why" grep -q "this is feature" "$STATE/log"
check "before building" not test -f "$STATE/built"
built
check "publishing refuses too" not publish

setup unpushed-commit
git commit -q --allow-empty -m local
check "release.sh refuses" not release
check "says why" grep -q "doesn't match origin/main" "$STATE/log"
check "before building" not test -f "$STATE/built"

setup up-to-date-main
release
check "gets past the branch check" test -f "$STATE/built"

echo
if [[ "$FAILED" == 0 ]]; then echo "All release checks passed."; else echo "Some release checks failed."; fi
exit "$FAILED"
