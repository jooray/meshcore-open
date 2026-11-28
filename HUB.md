# MeshCore Hub

MeshCore Hub is MeshCore Open with the Local API from
[zjs81/meshcore-open#628](https://github.com/zjs81/meshcore-open/pull/628), packaged
under its own Android identity (`today.cypherpunk.meshcorehub`) so it can be
distributed on Zapstore and installed next to the official app. The protocol is
specified at [jooray/meshcore-local-api](https://github.com/jooray/meshcore-local-api).

## Branches

```
upstream dev  <-  pr/local-api  <-  test/localapi-N  <-  hub
```

- `pr/local-api`: the pull request, rebased on upstream `dev`.
- `test/localapi-N`: the pull request plus the companion device and reconnect
  commits that are not part of it.
- `hub`: the latest `test/localapi-N` plus one packaging commit, always the last
  commit on the branch.

The packaging commit changes only what a separate identity needs:

- `applicationId` in `android/app/build.gradle.kts` (the Gradle `namespace`, the
  Kotlin package and the Dart package stay as upstream has them)
- the Android label in `AndroidManifest.xml` and the `MaterialApp` title
- the Local API default (on) in `lib/services/local_api/local_api_service.dart`
- `zapstore.yaml`, this file and `tools/hub_build.sh`

Whenever the pull request or upstream moves, rebuild `hub` instead of merging:

```sh
git fetch upstream origin
git switch hub
git rebase --onto origin/test/localapi-N HEAD~1   # replay only the packaging commit
git push --force-with-lease origin hub
```

## Versions

Version name `<upstream version>-hub.<n>`, for example `99.0.4-hub.1`.
Version code `<upstream build number> * 100 + <n>`: upstream `99.0.4+30` with hub
release 1 gives 3001. A new upstream build number always gives a higher code, and
`n` (1 to 99) counts hub releases on the same upstream version. Start `n` at 1
again after an upstream version bump.

## Build

Signed with the shared publisher key (certificate SHA-256
`79750fb49349ec3729be5a3e825507a15e47c6d987e854ae91d5d50a20b3a24d`). The script
links the signing properties as `android/key.properties` for the build, removes
the link afterwards and refuses an APK signed with any other certificate.

```sh
flutter pub get
flutter analyze --fatal-infos --fatal-warnings
flutter test
tools/hub_build.sh 1        # build/hub/meshcore-hub-99.0.4-hub.1.apk and build/hub/SHA256SUMS
```

`APP_SIGNING_PROPERTIES` overrides the default
`~/.apk-signing-keystore/signing.properties`.

## Release

The GitHub release must be a full release marked Latest; Zapstore's GitHub source
reads the latest release and picks the asset that matches `meshcore-hub-*.apk`.
The `localapi-test-*` releases stay pre-releases.

```sh
v=99.0.4-hub.1
git tag hub-v99.0.4-1 && git push origin hub hub-v99.0.4-1
gh release create hub-v99.0.4-1 -R jooray/meshcore-open --latest \
  --title "MeshCore Hub $v" --notes-file notes.md \
  build/hub/meshcore-hub-$v.apk build/hub/SHA256SUMS
~/go/bin/zsp publish --check zapstore.yaml    # prints the package id, signs nothing
```

The Zapstore publish itself is signed by the publisher's Nostr key and is run by
hand with `zsp publish zapstore.yaml`.

## Icon

The Hub icon is MeshCore Open's icon with the colours shifted (`magick -modulate 100,95,60`) and a hub badge (a node with three spokes, `#C67249`) in the lower right, inside the round mask. The launcher PNGs, the adaptive foreground, `mesh-icon.png`, `assets/icons/ic_foreground.png` and `metadata/en-US/images/icon.png` all carry it, so `flutter_launcher_icons` keeps it. In-app images (`assets/images/mesh-icon.png`) stay as upstream.
