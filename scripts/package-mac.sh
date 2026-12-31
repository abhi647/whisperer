#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-local}
case "$mode" in
  local) signing=(CODE_SIGN_IDENTITY=-) ;;
  public)
    : "${DEVELOPER_ID:?Set DEVELOPER_ID to your Developer ID Application identity}"
    : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool Keychain profile}"
    [[ "$DEVELOPER_ID" == "Developer ID Application: "* ]] || exit 1
    signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$DEVELOPER_ID" OTHER_CODE_SIGN_FLAGS=--timestamp ENABLE_HARDENED_RUNTIME=YES) ;;
  *) exit 2 ;;
esac
mkdir -p .build/packages
stage=$(mktemp -d "$PWD/.build/packages/stage.XXXXXX")
build="$PWD/.build/package-$mode"
xcodebuild -quiet -project Whisperer.xcodeproj -scheme Whisperer -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$build" ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' "${signing[@]}" build
app="$stage/Whisperer.app"
ditto "$build/Build/Products/Release/Whisperer.app" "$app"
codesign --verify --deep --strict "$app"
archs=$(lipo -archs "$app/Contents/MacOS/Whisperer")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
image="$PWD/.build/packages/Whisperer-$version-$mode-$(date +%Y%m%d-%H%M%S).dmg"
ln -s /Applications "$stage/Applications"
if [[ "$mode" == local ]]; then
  cp docs/LOCAL-BUILD.txt "$stage/READ ME FIRST.txt"
fi
hdiutil create -volname "Whisperer $mode" -srcfolder "$stage" -format UDZO "$image"
if [[ "$mode" == public ]]; then
  codesign --timestamp --sign "$DEVELOPER_ID" "$image"
  xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$image"
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature -v "$image"
fi
hdiutil verify "$image"
shasum -a 256 "$image"
