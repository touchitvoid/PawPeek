#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
name=$(<APP_NAME)
sparkleKey=${SPARKLE_PRIVATE_KEY:-}
unset SPARKLE_PRIVATE_KEY

mkdir -p build dist
work=$(mktemp -d "$PWD/build/dmg.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ ${1:-} == --sign-release ]]; then
    for file in "$name-macOS-arm64.dmg" "$name-Windows-x64.exe" "$name-Windows-arm64.exe"; do
        [[ -s dist/$file && ! -L dist/$file ]] || { echo "Missing release asset: $file" >&2; exit 1; }
    done
elif [[ $# != 0 ]]; then
    echo "Usage: $0 [--sign-release]" >&2
    exit 1
else
    if [[ -n ${MAC_NOTARY_PROFILE:-} && -z ${MAC_SIGN_IDENTITY:-} ]]; then
        echo 'MAC_NOTARY_PROFILE requires MAC_SIGN_IDENTITY' >&2
        exit 1
    fi
    ./build.sh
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
    rm -f dist/appcast.xml dist/SHA256SUMS.sig
    mv "$dmg" dist/
    echo "$PWD/dist/$name-macOS-arm64.dmg"
    if [[ -z $sparkleKey && -z ${SPARKLE_KEY_ACCOUNT:-} ]]; then exit 0; fi
fi

sign_update() {
    local tool=build/.sparkle/2.11.0/bin/sign_update
    if [[ -n $sparkleKey ]]; then
        print -r -- "$sparkleKey" | "$tool" --ed-key-file - "$@"
    elif [[ -n ${SPARKLE_KEY_ACCOUNT:-} ]]; then
        "$tool" --account "$SPARKLE_KEY_ACCOUNT" "$@"
    else
        echo 'Missing SPARKLE_PRIVATE_KEY or SPARKLE_KEY_ACCOUNT' >&2
        return 1
    fi
}

version=$(<VERSION)
[[ $name == PawPeek && $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "Invalid APP_NAME or VERSION" >&2; exit 1; }
repo=${UPDATE_REPOSITORY-$(<UPDATE_REPOSITORY)}
[[ $repo =~ '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$' ]] || { echo "Invalid UPDATE_REPOSITORY" >&2; exit 1; }
dmg="dist/$name-macOS-arm64.dmg"
signature=$(sign_update -p "$dmg")
swift - "$dmg" "$signature" "$(<SPARKLE_PUBLIC_KEY)" <<'SWIFT'
import CryptoKit
import Foundation

let args = CommandLine.arguments
let data = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
guard let signature = Data(base64Encoded: args[2]), let rawKey = Data(base64Encoded: args[3]),
      try Curve25519.Signing.PublicKey(rawRepresentation: rawKey).isValidSignature(signature, for: data) else {
    print("Sparkle signature does not match SPARKLE_PUBLIC_KEY")
    exit(1)
}
SWIFT

feed="$work/appcast.xml"
cat > "$feed" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$name</title>
    <sparkle:bundleIdentifier>io.github.touchitvoid.pawpeek</sparkle:bundleIdentifier>
    <item>
      <title>$name $version</title>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/$repo/releases/download/v$version/${dmg:t}"
                 length="$(stat -f %z "$dmg")" type="application/octet-stream"
                 sparkle:edSignature="$signature" />
    </item>
  </channel>
</rss>
XML
sign_update "$feed"
sign_update --verify "$feed"
if [[ ${1:-} == --sign-release ]]; then
    # Bind the tag and platform filenames to the digests, including the final signed feed.
    (
        cd dist
        print -r -- "# PawPeek v$version"
        shasum -a 256 "$name-macOS-arm64.dmg" "$name-Windows-x64.exe" "$name-Windows-arm64.exe"
        cd "$work"
        shasum -a 256 appcast.xml
    ) > "$work/SHA256SUMS"
    sign_update -p "$work/SHA256SUMS" > "$work/SHA256SUMS.sig"
    sign_update --verify "$work/SHA256SUMS" "$(<"$work/SHA256SUMS.sig")"
    mv "$work/SHA256SUMS" "$work/SHA256SUMS.sig" dist/
fi
mv "$feed" dist/
echo "$PWD/dist/appcast.xml"
