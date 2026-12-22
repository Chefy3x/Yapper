# Releasing Yapper

Users install Yapper from the DMG attached to each [GitHub Release](https://github.com/Chefy3x/Yapper/releases)
(the site's download button always points at the latest one). Installed copies
update themselves via [Sparkle](https://sparkle-project.org), which reads
[`site/appcast.xml`](site/appcast.xml) from this repo's `main` branch.

## One-time setup

1. **Developer ID certificate** — in Xcode → Settings → Accounts → Manage
   Certificates, create a *Developer ID Application* certificate (requires a
   paid Apple Developer account). Distribution signing uses this; day-to-day
   dev signing config stays in the gitignored `project-local.yml`.
2. **Notarization credentials** — create an app-specific password at
   [account.apple.com](https://account.apple.com), then store it:

   ```sh
   xcrun notarytool store-credentials yapper-notary \
       --apple-id <your-apple-id> --team-id <your-team-id>
   ```

   The release script reads the profile name from `$NOTARY_PROFILE`
   (default `yapper-notary`). Nothing is stored in the repo.
3. **Sparkle EdDSA key** — already in the login Keychain (`generate_keys`
   created it; its public half is `SUPublicEDKey` in `project.yml`). If it is
   ever lost, shipped apps can no longer verify updates — back it up with
   `generate_keys -x <file>` somewhere safe (not the repo).
4. **Tools** — `xcodegen`, `create-dmg` and `gh` (authenticated) on `PATH`. The script
   downloads Sparkle's CLI tools on first run and caches them in
   `~/Library/Caches/YapperRelease`. The DMG window (background, arrow, icon spots) is
   `scripts/make-dmg.sh` plus `scripts/dmg/`; run `scripts/make-dmg.sh <Yapper.app> <out.dmg>`
   on any build to preview it, and `scripts/dmg/render-background.sh` after editing the art.

## Cutting a release

```sh
./scripts/release.sh 0.2.0
```

The script:

1. Bumps `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`
   (and the version pill on the site), regenerates the Xcode project.
2. Archives Release, exports with Developer ID signing.
3. Notarizes and staples the app, wraps it in `build/release/Yapper.dmg`,
   then notarizes and staples the DMG too. With `NOTARIZE=0` it skips both
   (no Apple Developer Program membership: notarytool answers 403); the DMG is
   still Developer ID signed, and first launch needs *Open Anyway* in System
   Settings → Privacy & Security, which the site's setup section walks through.
4. Signs the DMG with the Sparkle key and prepends an entry to
   `site/appcast.xml`.
5. Asks before publishing, then, in this order: commits the version bump +
   appcast, pushes the tag, creates the GitHub release with the DMG attached,
   downloads that DMG back to check it, and only then pushes `main`.

It refuses to start unless you're on `main` and level with `origin/main`, and the version is
new: an existing tag or release counts as used, even a draft.

Review the diff before answering yes at step 5. Updates go live the moment the
appcast lands on `main`, which is why that push comes last: if anything before
it fails, no update has been announced, and the script prints the one command
that picks up where it stopped. Running apps pick an update up on their next
scheduled check, or immediately via Settings → About → *Check for Updates…*.

After exporting, it runs `scripts/check-credits.sh`, which stops the release if the app is missing
the license text of any package it was built from. When a dependency is added or updated, add its
text to `Yapper/Resources/Credits.txt` and its row to `THIRD_PARTY_NOTICES.md`.

`scripts/test-release.sh` checks that order and the branch rule in a temp folder,
with stand-ins for GitHub. It publishes nothing.

## If a release goes bad

Remove the `<item>` from `site/appcast.xml` and push, then delete the GitHub
release and tag, so nobody is offered a download that's gone. Apps that already updated stay on the pulled
version until the next release; ship a fixed version promptly.
