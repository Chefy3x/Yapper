# Release steps that decide what users see and when. Sourced by release.sh and test-release.sh.
# Every function returns non-zero instead of exiting, so a caller can stop where it is.

RELEASE_BRANCH=main

# A release is built from exactly what is on GitHub's main: right branch, nothing missing,
# nothing unpushed. Installed copies read the update feed from main, too.
require_release_branch() {
    local branch
    branch=$(git symbolic-ref --short -q HEAD || echo "a detached HEAD")
    if [[ "$branch" != "$RELEASE_BRANCH" ]]; then
        echo "error: releases are cut from $RELEASE_BRANCH, and this is $branch." >&2
        return 1
    fi
    git fetch --quiet origin "$RELEASE_BRANCH" || { echo "error: couldn't fetch origin/$RELEASE_BRANCH." >&2; return 1; }
    if [[ "$(git rev-parse HEAD)" != "$(git rev-parse FETCH_HEAD)" ]]; then
        echo "error: $RELEASE_BRANCH doesn't match origin/$RELEASE_BRANCH. Pull or push first." >&2
        return 1
    fi
}

# A version is used once its tag or its release exists, drafts included. The feed can't say so:
# entries get taken out of it.
require_new_version() {
    local tag="v$1" found
    found=$(git ls-remote --tags origin "refs/tags/$tag") || { echo "error: couldn't read the tags on origin." >&2; return 1; }
    if [[ -n "$found" ]] || gh release view "$tag" >/dev/null 2>&1; then
        echo "error: $1 is already on GitHub, as a tag or a release (maybe a draft). Use a new version." >&2
        return 1
    fi
}

# add_appcast_entry <version> <build> <min macOS> <signature> <length> <owner/repo>
# Puts the entry first in the feed, which may have no entries at all.
add_appcast_entry() {
    APPCAST_VERSION="$1" APPCAST_BUILD="$2" APPCAST_MIN_OS="$3" \
    APPCAST_SIG="$4" APPCAST_LEN="$5" APPCAST_REPO="$6" \
    APPCAST_DATE="$(LC_ALL=en_US.UTF-8 date +"%a, %d %b %Y %H:%M:%S %z")" \
    python3 - <<'PY'
import os, pathlib
e = os.environ
item = f"""
        <item>
            <title>Version {e['APPCAST_VERSION']}</title>
            <link>https://github.com/{e['APPCAST_REPO']}/releases/tag/v{e['APPCAST_VERSION']}</link>
            <pubDate>{e['APPCAST_DATE']}</pubDate>
            <sparkle:version>{e['APPCAST_BUILD']}</sparkle:version>
            <sparkle:shortVersionString>{e['APPCAST_VERSION']}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>{e['APPCAST_MIN_OS']}</sparkle:minimumSystemVersion>
            <enclosure
                url="https://github.com/{e['APPCAST_REPO']}/releases/download/v{e['APPCAST_VERSION']}/Yapper.dmg"
                type="application/octet-stream"
                sparkle:edSignature="{e['APPCAST_SIG']}"
                length="{e['APPCAST_LEN']}"/>
        </item>"""
p = pathlib.Path("site/appcast.xml")
xml = p.read_text()
marker = "<language>en</language>"
assert marker in xml, "appcast is missing its <language> marker line"
p.write_text(xml.replace(marker, marker + item, 1))
PY
}

# publish_release <version> <dmg>
#
# Installed copies update as soon as the appcast entry reaches main, so main is pushed last,
# after the DMG has been downloaded back from its public address and matches. If a step fails
# nothing has been announced; running it again picks up where it stopped.
publish_release() {
    local version="$1" dmg="$2" tag="v$1" repo branch draft url check try
    [[ -f "$dmg" ]] || { echo "error: $dmg not found" >&2; return 1; }
    branch=$(git symbolic-ref --short -q HEAD || true)
    [[ "$branch" == "$RELEASE_BRANCH" ]] || { echo "error: not on $RELEASE_BRANCH; nothing was published." >&2; return 1; }
    grep -q "<sparkle:shortVersionString>$version<" site/appcast.xml \
        || { echo "error: site/appcast.xml has no entry for $version" >&2; return 1; }

    # main may have moved during the build. Find out now, not after the release is public.
    git fetch --quiet origin "$RELEASE_BRANCH" || { echo "error: couldn't fetch origin/$RELEASE_BRANCH; nothing was published." >&2; return 1; }
    if ! git merge-base --is-ancestor FETCH_HEAD HEAD; then
        echo "error: origin/$RELEASE_BRANCH has moved since this build; nothing was published." >&2
        return 1
    fi

    # Only these files, whatever else happens to be staged.
    if ! git diff --quiet HEAD -- project.yml site/appcast.xml site/index.html; then
        git commit --quiet -m "Release $tag" -- project.yml site/appcast.xml site/index.html || return 1
    fi

    # The tag carries the release commit to GitHub without moving main.
    if ! git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; then
        git tag "$tag" || return 1
    elif [[ "$(git rev-parse "$tag^{commit}")" != "$(git rev-parse HEAD)" ]]; then
        echo "error: tag $tag already points at another commit." >&2
        return 1
    fi
    git push --quiet origin "refs/tags/$tag" || { echo "error: couldn't push $tag; no update was announced." >&2; return 1; }

    # An upload that broke off leaves a draft, and nobody can download from a draft.
    draft=$(gh release view "$tag" --json isDraft --jq .isDraft 2>/dev/null) || draft=""
    if [[ "$draft" == true ]]; then
        echo "error: $tag exists only as a draft; no update was announced." >&2
        echo "Delete the draft with: gh release delete $tag" >&2
        return 1
    elif [[ -z "$draft" ]]; then
        gh release create "$tag" "$dmg" --verify-tag --title "Yapper $version" --generate-notes \
            || { echo "error: the GitHub release failed; no update was announced." >&2; return 1; }
    fi

    repo=$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')
    url="https://github.com/$repo/releases/download/$tag/$(basename "$dmg")"
    echo "==> Checking the download at $url"
    check=$(mktemp) || return 1
    for try in 1 2 3 4 5; do
        if curl -fsSL -o "$check" "$url" && cmp -s "$check" "$dmg"; then break; fi
        if [[ "$try" == 5 ]]; then
            rm -f "$check"
            echo "error: the public download is missing or isn't this DMG; no update was announced." >&2
            return 1
        fi
        sleep "${RELEASE_RETRY_DELAY:-5}"
    done
    rm -f "$check"

    if ! git push origin "$RELEASE_BRANCH"; then
        echo "error: the download is up, but the push to $RELEASE_BRANCH failed, so no update was announced." >&2
        return 1
    fi
    echo "==> Published. The download is up and the update is announced."
}
