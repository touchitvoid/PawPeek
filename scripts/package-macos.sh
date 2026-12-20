#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
if [[ -n ${MAC_NOTARY_PROFILE:-} && -z ${MAC_SIGN_IDENTITY:-} ]]; then
    echo 'MAC_NOTARY_PROFILE requires MAC_SIGN_IDENTITY' >&2
    exit 1
fi
./build.sh
name=$(<APP_NAME)
mkdir -p dist
work=$(mktemp -d "$PWD/build/dmg.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/volume"
ditto "build/$name.app" "$work/volume/$name.app"
ln -s /Applications "$work/volume/Applications"
dmg="$work/$name-macOS-arm64.dmg"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "$name" -srcfolder "$work/volume" "$dmg"
if [[ -n ${MAC_SIGN_IDENTITY:-} ]]; then
    codesign --force --timestamp --sign "$MAC_SIGN_IDENTITY" "$dmg"
    codesign --verify --strict "$dmg"
fi
if [[ -n ${MAC_NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$MAC_NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
hdiutil verify -quiet "$dmg"
mv "$dmg" dist/
echo "$PWD/dist/$name-macOS-arm64.dmg"
