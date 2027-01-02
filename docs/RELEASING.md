# Releasing Tabbit

A release is one signed, notarised `Tabbit.dmg` plus `appcast.xml` (the update feed), both attached to a GitHub
release on [platret/tabbit](https://github.com/platret/tabbit/releases). `make release` builds both.

## One-time setup

1. **Developer ID certificate.** Xcode › Settings › Accounts › (your team) › Manage Certificates… › + ›
   Developer ID Application. `make release` finds it in your keychain.
2. **Notary profile.** The first `make release` asks for your Apple ID and an app-specific password
   (make one at [account.apple.com](https://account.apple.com) › Sign-In and Security › App-Specific Passwords)
   and saves them in the keychain as the profile `tabbit`.
3. **Update signing key.** The first `make release` offers to make Tabbit's update key (Sparkle EdDSA) in your
   login keychain. The public half goes into the app; the private half signs every update.
   **Back it up once** (the release script prints the exact path to the tool):

   ```sh
   build/ReleaseDerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/Desktop/tabbit-update-key.txt
   ```

   Keep the file in a password manager, then delete it. If the key is lost, installed copies cannot check new
   updates and everyone has to reinstall by hand. On a new Mac, import it with `generate_keys -f <file>`.

The tools in step 3 appear after Xcode resolves packages (the release script does that first).

## Every release

1. Raise the versions in `project.yml`:
   - `MARKETING_VERSION`, for example `0.1.1` (what people see).
   - `CURRENT_PROJECT_VERSION`, always up by one. Sparkle compares this number, so an update with the same or a
     lower build number never reaches anyone.
2. Write the notes in `scripts/release/notes/<version>.html` (a short HTML fragment; it shows in the update
   window and on the GitHub release).
3. Commit, but do not push `main` yet. A push to `main` deploys the website, and its Download button and brew
   line only work once the release and the cask are out (before the first release there is no "latest" release
   at all, so GitHub answers 404).
4. `make release`. It checks the tag is new, builds, signs, notarises, makes the DMG, signs the update, and
   writes `build/release/Tabbit.dmg` and `build/release/appcast.xml`. At the end it prints the size and sha256.
5. `make publish`. It checks what was built, asks once, then does the steps below in order. If one fails, fix the
   cause and run it again: it skips what is already out.

### The same by hand

1. Push only the tag, then publish the release with both files (not as a draft or prerelease, or
   `releases/latest` will not find it):

   ```sh
   git tag v0.1.0 && git push origin v0.1.0
   gh release create v0.1.0 build/release/Tabbit.dmg build/release/appcast.xml --verify-tag \
     --title "Tabbit 0.1.0" --notes-file build/release/github-notes.html
   ```

   `build/release/github-notes.html` is written by `make release`: the version's notes, then
   `scripts/release/github-release-footer.html` (a short paragraph on what Tabbit is, with the download and Homebrew
   lines). The update window inside the app shows the notes alone.

2. Update the cask in your clone of [platret/homebrew-tap](https://github.com/platret/homebrew-tap) with the
   script, which checks the values, then commit and push the tap:

   ```sh
   scripts/release/update-cask.sh 0.1.0 <sha256 from make release> <homebrew-tap-clone>/Casks/tabbit.rb
   ```

   The tap's cask must never go out with the placeholder sha256 (all zeros); `brew install` would fail for
   everyone. To set up the tap the first time, copy `packaging/homebrew-tap` into the new repo and run the
   script on its `Casks/tabbit.rb` before the first push.
3. Push `main`. The website goes live now, with the release and cask already in place. The website reads the
   version from `packaging/homebrew-tap/Casks/tabbit.rb` (the in-repo copy of the cask, bumped the same way), so
   commit that cask bump before pushing `main`.

Useful switches: `ALLOW_EXISTING_TAG=1` rebuilds a version that is already tagged, `NOTARY_PROFILE=name` and
`SPARKLE_ACCOUNT=name` pick another saved profile or key.

## How updates reach people

- **Website:** the Download button points at `releases/latest/download/Tabbit.dmg`, so it always serves the newest
  release.
- **In the app:** Tabbit reads `releases/latest/download/appcast.xml` when it starts. If the build number there is
  higher, it shows the update window with your notes, then downloads, checks the signature against the key built
  into the app, and installs in place. People can also use Check for Updates… in the menu.
- **Homebrew:** `brew tap platret/tap && brew trust platret/tap && brew install --cask tabbit` installs the version in the cask. After that the app
  updates itself like any other copy, so keeping the cask current mostly matters for new installs.

Local and CI builds have an empty update key (`SPARKLE_PUBLIC_KEY` in `project.yml`), so they never offer
updates. Only `make release` puts the real key in.
