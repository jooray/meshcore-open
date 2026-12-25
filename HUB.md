# MeshCore Hub

MeshCore Hub is MeshCore Open with the Local API from
[zjs81/meshcore-open#628](https://github.com/zjs81/meshcore-open/pull/628), packaged
under its own Android identity (`today.cypherpunk.meshcorehub`) so it can be
distributed on Zapstore and installed next to the official app. The protocol is
specified at [jooray/meshcore-local-api](https://github.com/jooray/meshcore-local-api).

This file, `tools/hub_build.sh` and `zapstore.yaml` exist only on the `hub` branch.

## Branches

```
upstream dev  <-  pr/channel-data-events  <-  pr/local-api  <-  test/localapi-N  <-  hub
```

| Branch (on `origin` = jooray/meshcore-open) | What it is |
|---|---|
| `pr/channel-data-events` | Head of upstream PR #619 (live mesh events, generic channel data): one commit on upstream `dev`. |
| `pr/local-api` | Head of upstream PR #628 (the Local API). Its first commit is the #619 commit, so #628 contains #619. |
| `test/localapi-N` | `pr/local-api` plus the commits that are not part of any PR yet: reconnect on start, Companion Device Manager association, the Connect on start / Keep connected settings, start without a window. Numbered upwards; a new number for every rebuild, old ones stay. |
| `hub` | The newest `test/localapi-N` plus **one** packaging commit, always the last commit on the branch. |
| `hub-next` | A rebuilt `hub` pushed by an agent that may not force-push; it becomes `hub` once Juraj force-pushes it. |
| `*-rebased` (`pr/local-api-rebased`, `pr/channel-data-events-rebased`) | Rebased PR heads pushed under a new name for the same reason; force-push them onto the PR branch to update the PR. |

Since 99.0.5-hub.5, `hub` also has commits after the packaging commit: features of the
official MeshCore app that upstream does not have yet (offered in
[zjs81/meshcore-open#826](https://github.com/zjs81/meshcore-open/issues/826)), merged
from one `parity/<feature>` branch each, and the fix that lets the phone sleep while a
radio is connected. A rebuild has to carry them over too:
`git log --first-parent hub-v99.0.5-2..hub-v99.0.5-5` lists them. Drop a feature from the
list once upstream merges it.

Merged and no longer maintained here: #670 (`fix/background-service-stops-on-pause`),
#685 (`pr/sk-missing-strings`), #694 (`feat/slovakia-preset`), #695
(`feat/message-resend`). `feat/local-api`, `feat/local-api-zero-hop`,
`pr/local-api-regions` and `feat/android-companion-device` are older working branches
whose commits are now in `pr/local-api` or `test/localapi-N`.

The packaging commit changes only what a separate identity needs:

- `applicationId` in `android/app/build.gradle.kts` (the Gradle `namespace`, the
  Kotlin package and the Dart package stay as upstream has them)
- the Android label in `AndroidManifest.xml` and the `MaterialApp` title
- `test/app_name_and_icon_test.dart`: those two files are expected to say
  "MeshCore Hub", every other platform "MeshCore Open"
- the Local API default (on) in `lib/services/local_api/local_api_service.dart`
- the icons (see Icon)
- `zapstore.yaml`, this file and `tools/hub_build.sh`

## Rebuilding on upstream

Rebuild, never merge: every branch above is rebased, so a rebuild rewrites them.

1. **#619.** `git rebase upstream/dev` on `pr/channel-data-events`. The conflicts are
   in `lib/connector/meshcore_connector.dart`. Upstream has its own
   `sendChannelData` (chess, MCOimg): keep one method with upstream's
   `isConnected` guard and our `region`, payload checks and outgoing event, and emit
   every parsed GRP_DATA frame on `meshEvents` before upstream's per-type dispatch
   in `_handleIncomingChannelData`.
2. **#628.** `git rebase --onto <rebased #619> <old #619 commit>` on `pr/local-api`.
3. **Translations.** The `.arb` files and the generated `lib/l10n/app_localizations*.dart`
   and `untranslated.json` conflict on nearly every rebase. Never hand-merge the
   generated files:
   - `.arb`: keep upstream's file byte for byte and append the keys our commit adds
     (a three-way merge by key of stages 1, 2 and 3). Drop any key that is not in
     `app_en.arb`: an older rebase once resurrected three IPFS gateway strings that
     upstream had deleted.
   - generated files: `git checkout --ours` them, then `flutter gen-l10n` and add the
     result. After the last commit, `flutter gen-l10n` must leave the tree clean.
4. **test/localapi-N+1.** A new branch from the rebased `pr/local-api`, then
   `git cherry-pick` the four non-PR commits from the previous `test/localapi-N`
   (`git log --oneline pr/local-api..test/localapi-N`). Upstream keeps one Flutter
   engine per process (`MainActivity.ENGINE_ID`, it outlives the activity while the
   background service runs); the Companion Device start without a window must start
   that same engine (`MainActivity.startWithoutWindow`), never a second one.
5. **hub.** `git switch -c hub-next test/localapi-N+1 && git cherry-pick <packaging commit>`.
   Check `documentation/app-name-and-icon.md` upstream for new places that show the
   name or icon.
6. Checks on every branch, with the Flutter version `pubspec.yaml` pins
   (`environment: flutter:`, CI reads it with `flutter-version-file`):

   ```sh
   flutter pub get
   dart format --output=none --set-exit-if-changed .
   flutter analyze --fatal-infos --fatal-warnings
   flutter test
   ```

   Compare a failing test with a plain `upstream/dev` worktree before calling it ours.
7. Push the new `test/localapi-N+1` and the rebuilt branches. Updating `hub`, the
   PR branches and an existing `test/localapi-N` is a force-push:

   ```sh
   git push --force-with-lease origin hub-next:hub
   git push --force-with-lease origin pr/channel-data-events-rebased:pr/channel-data-events
   git push --force-with-lease origin pr/local-api-rebased:pr/local-api
   ```

## Versions

Version name `<upstream version>-hub.<n>`, for example `99.0.5-hub.1`.
Version code `<upstream build number> * 100 + <n>`: upstream `99.0.5+31` with hub
release 1 gives 3101. A new upstream build number always gives a higher code, and
`n` (1 to 99) counts hub releases on the same upstream version. Start `n` at 1
again after an upstream version bump. The upstream version is the `version:` line in
`pubspec.yaml`; `tools/hub_build.sh` reads it, nothing in the tree is edited.

## Build

Signed with the shared publisher key (certificate SHA-256
`79750fb49349ec3729be5a3e825507a15e47c6d987e854ae91d5d50a20b3a24d`). The script
links the signing properties as `android/key.properties` for the build, removes
the link afterwards and refuses an APK signed with any other certificate. Gradle
runs on Android Studio's JDK (`JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"`).

```sh
flutter pub get
flutter analyze --fatal-infos --fatal-warnings
flutter test
tools/hub_build.sh 1        # build/hub/meshcore-hub-99.0.5-hub.1.apk and build/hub/SHA256SUMS
```

`APP_SIGNING_PROPERTIES` overrides the default
`~/.apk-signing-keystore/signing.properties`.

## Release

The GitHub release must be a full release marked Latest; Zapstore's GitHub source
(`zapstore.yaml` at the root of this branch, `match: ^meshcore-hub-…\.apk$`) reads the
latest release and picks the asset that matches `meshcore-hub-*.apk`. The
`localapi-test-*` releases of the test branches stay pre-releases. Tag the commit
that was built, which is the tip of `hub` (or `hub-next` before it is force-pushed).

```sh
v=99.0.5-hub.1; t=hub-v99.0.5-1
git tag $t && git push origin $t
gh release create $t -R jooray/meshcore-open --latest \
  --title "MeshCore Hub $v" --notes-file notes.md \
  build/hub/meshcore-hub-$v.apk build/hub/SHA256SUMS
~/go/bin/zsp publish --check zapstore.yaml    # prints {"package_id":"today.cypherpunk.meshcorehub"}, signs nothing
```

The Zapstore publish itself is signed by the publisher's Nostr key through Amber and
is run by hand (see the `zapstore-android` skill):

```sh
SIGN_WITH="$(sed -n 's/^SIGN_WITH=//p' ~/projects/PulseLibre/.env)" ~/go/bin/zsp publish --skip-preview zapstore.yaml
```

Verify on the relay that the release event carries the new version:

```sh
~/go/bin/nak req -k 30063 -a dab6c6065c439b9bafb0b0f1ff5a0c68273bce5c1959a4158ad6a70851f507b6 -l 10 wss://relay.zapstore.dev \
  | grep -o '"d","today.cypherpunk.meshcorehub@[^"]*"'    # "d","today.cypherpunk.meshcorehub@99.0.5-hub.1"
```

## Icon

The Hub icon is MeshCore Open's icon with the colours shifted (`magick -modulate 100,95,60`) and a hub badge (a node with three spokes, `#C67249`) in the lower right, inside the round mask. The launcher PNGs, the adaptive foreground, `mesh-icon.png`, `assets/icons/ic_foreground.png` and `metadata/en-US/images/icon.png` all carry it, so `flutter_launcher_icons` keeps it. In-app images (`assets/images/mesh-icon.png`) stay as upstream.
