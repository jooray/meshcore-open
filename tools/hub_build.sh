#!/usr/bin/env bash
# Build a signed MeshCore Hub release APK. See HUB.md.
#
#   tools/hub_build.sh <hub release number>
#
# Version name: <upstream version>-hub.<n>, e.g. 99.0.4-hub.1
# Version code: <upstream build number> * 100 + <n>, e.g. 30 * 100 + 1 = 3001
# Output: build/hub/meshcore-hub-<version name>.apk and build/hub/SHA256SUMS
set -euo pipefail

n="${1:?usage: tools/hub_build.sh <hub release number, 1..99>}"
[[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= 99 )) || { echo "hub release number must be 1..99" >&2; exit 1; }

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

line="$(sed -n 's/^version: *//p' pubspec.yaml)"
upstream_name="${line%%+*}"
upstream_code="${line##*+}"
name="${upstream_name}-hub.${n}"
code=$(( upstream_code * 100 + n ))

props="${APP_SIGNING_PROPERTIES:-$HOME/.apk-signing-keystore/signing.properties}"
expected_cert="79750fb49349ec3729be5a3e825507a15e47c6d987e854ae91d5d50a20b3a24d"
[[ -f "$props" ]] || { echo "signing properties not found: $props" >&2; exit 1; }
[[ -e android/key.properties ]] && { echo "android/key.properties already exists; remove it first" >&2; exit 1; }
ln -s "$props" android/key.properties
trap 'rm -f android/key.properties' EXIT

echo "Building MeshCore Hub $name (versionCode $code)"
flutter build apk --release --build-name "$name" --build-number "$code"

apk="build/app/outputs/flutter-apk/app-release.apk"
build_tools="$(printf '%s\n' "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/*/ | sort -V | tail -1)"
certs="$("${build_tools}apksigner" verify --print-certs "$apk" 2>/dev/null \
  | sed -n 's/^.*certificate SHA-256 digest: //p' | sort -u)"
[[ "$certs" == "$expected_cert" ]] || { echo "unexpected signing certificate: ${certs:-none}" >&2; exit 1; }

mkdir -p build/hub
out="meshcore-hub-${name}.apk"
cp "$apk" "build/hub/$out"
(cd build/hub && shasum -a 256 "$out" > SHA256SUMS)
echo "build/hub/$out"
cat build/hub/SHA256SUMS
