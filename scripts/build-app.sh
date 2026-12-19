#!/bin/bash
# Builds dist/Dropnest.app for Apple silicon and Intel, and dist/Dropnest-<version>.dmg.
# Needs only the Xcode command line tools (xcode-select --install).
#
#   scripts/build-app.sh [version]
#
# Optional, for builds that open without a security warning on other Macs:
#   SIGN_IDENTITY   "Developer ID Application: …" certificate in your keychain
#   NOTARY_PROFILE  profile saved with `xcrun notarytool store-credentials`
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-1.0.0}"
version="${version#v}"
[[ "$version" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "Version must look like 1.2.3, got: $version" >&2; exit 1; }
identity="${SIGN_IDENTITY:--}"
app="dist/Dropnest.app"
dmg="dist/Dropnest-$version.dmg"

binaries=()
for arch in arm64 x86_64; do
  echo "==> Building for $arch"
  options=(-c release --product Dropnest --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch")
  swift build "${options[@]}"
  binaries+=("$(swift build "${options[@]}" --show-bin-path)/Dropnest")
done

echo "==> Assembling $app"
rm -rf "$app" "$dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Dropnest"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"

echo "==> Signing"
if [[ "$identity" == "-" ]]; then
  codesign --force --sign - "$app"
else
  codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict "$app"

echo "==> Packaging $dmg"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
cp -R "$app" "$staging/"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname "Dropnest" -srcfolder "$staging" -format UDZO "$dmg"

if [[ "$identity" != "-" && -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing"
  codesign --force --timestamp --sign "$identity" "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
echo "==> Done: $app and $dmg"
