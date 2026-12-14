#!/bin/zsh
# Builds "KVM Mouse Switch.app" (universal), signs it with Developer ID, notarizes and staples it,
# and packs a notarized DMG into dist/. Also builds the diagnostic CLI into build/mx-kvm-switch.
#
#   ./scripts/build-app.sh              build + sign + notarize + DMG
#   ./scripts/build-app.sh --no-notarize
#
# Env: SIGN_IDENTITY (SHA-1 of a "Developer ID Application" cert; default: first one in the keychain)
#      ASC_CONFIG    (JSON with keyId, issuerId, p8Path; default ~/.appstoreconnect/fastlane-cli.json)
set -euo pipefail
cd "${0:A:h}/.."

notarize=1
[[ "${1:-}" == "--no-notarize" ]] && notarize=0

app_name="KVM Mouse Switch"
executable="KVMMouseSwitch"
app="build/$app_name.app"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build_number=$(date +%Y%m%d%H%M)
dmg="dist/KVM-Mouse-Switch-$version.dmg"
asc_config="${ASC_CONFIG:-$HOME/.appstoreconnect/fastlane-cli.json}"

core=(src/core/*.swift)
app_sources=(src/app/*.swift)
swift_flags=(-O -swift-version 5)

echo "==> Compiling (version $version, build $build_number)"
rm -rf build && mkdir -p build dist
for arch in arm64 x86_64; do
  swiftc "${swift_flags[@]}" -parse-as-library -target "$arch-apple-macos13.0" \
    "${core[@]}" "${app_sources[@]}" -o "build/$executable-$arch"
  swiftc "${swift_flags[@]}" -target "$arch-apple-macos13.0" \
    "${core[@]}" src/cli/main.swift -o "build/mx-kvm-switch-$arch"
done
lipo -create build/$executable-{arm64,x86_64} -output "build/$executable"
lipo -create build/mx-kvm-switch-{arm64,x86_64} -output build/mx-kvm-switch
rm build/$executable-{arm64,x86_64} build/mx-kvm-switch-{arm64,x86_64}

echo "==> Assembling $app"
[[ -f resources/AppIcon.icns ]] || scripts/make-icns.sh
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mv "build/$executable" "$app/Contents/MacOS/$executable"
cp Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build_number" "$app/Contents/Info.plist"
cp resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')}"
if [[ -z "$identity" ]]; then
  echo "No Developer ID Application certificate found" >&2
  exit 1
fi
echo "==> Signing with $identity"
codesign --force --options runtime --timestamp --sign "$identity" build/mx-kvm-switch
codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"

notary_submit() {
  local key_id issuer p8 out id
  key_id=$(jq -r .keyId "$asc_config")
  issuer=$(jq -r .issuerId "$asc_config")
  p8=$(jq -r .p8Path "$asc_config")
  out=$(xcrun notarytool submit "$1" --key "$p8" --key-id "$key_id" --issuer "$issuer" \
    --wait --output-format json)
  echo "$out" | jq -r '"    \(.id): \(.status)"'
  if [[ $(echo "$out" | jq -r .status) != "Accepted" ]]; then
    id=$(echo "$out" | jq -r .id)
    xcrun notarytool log "$id" --key "$p8" --key-id "$key_id" --issuer "$issuer" >&2 || true
    exit 1
  fi
}

if (( notarize )); then
  echo "==> Notarizing the app"
  ditto -c -k --keepParent "$app" "build/$executable.zip"
  notary_submit "build/$executable.zip"
  rm "build/$executable.zip"
  xcrun stapler staple "$app"
fi

echo "==> Building $dmg"
stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "$app_name" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
rm -rf "$stage"
codesign --force --timestamp --sign "$identity" "$dmg"

if (( notarize )); then
  echo "==> Notarizing the DMG"
  notary_submit "$dmg"
  xcrun stapler staple "$dmg"
  echo "==> Gatekeeper checks"
  spctl -a -vv -t exec "$app"
  spctl -a -vv -t open --context context:primary-signature "$dmg"
  xcrun stapler validate "$dmg"
fi

echo
echo "App: $(pwd)/$app"
echo "DMG: $(pwd)/$dmg"
echo "CLI: $(pwd)/build/mx-kvm-switch"
