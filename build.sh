#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
name=$(<APP_NAME)
version=$(<VERSION)
repo=${UPDATE_REPOSITORY-$(cat UPDATE_REPOSITORY 2>/dev/null || true)}
[[ $name =~ '^[A-Za-z][A-Za-z0-9-]*$' && $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "Invalid APP_NAME or VERSION" >&2; exit 1; }
if [[ -n $repo ]]; then
    [[ $repo =~ '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$' ]] || { echo "Invalid UPDATE_REPOSITORY" >&2; exit 1; }
    publicKey=$(<SPARKLE_PUBLIC_KEY)
    [[ $publicKey =~ '^[A-Za-z0-9+/]{43}=$' ]] || { echo "Invalid SPARKLE_PUBLIC_KEY" >&2; exit 1; }
fi

mkdir -p build/.sparkle
zmodload zsh/system
touch build/.sparkle/build.lock
zsystem flock build/.sparkle/build.lock
work=$(mktemp -d "$PWD/build/app.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
sparkleVersion=2.11.0
sdk="$PWD/build/.sparkle/$sparkleVersion"
archiveHash=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
binaryHash=d83cfc0bf8c162862081d1ebd876ce619a81bd91f78ae384f4c08173f12e66e2
if [[ -L $sdk || ! -f $sdk/LICENSE || ! -x $sdk/Sparkle.framework/Sparkle ]] ||
    ! echo "$binaryHash  $sdk/Sparkle.framework/Sparkle" | shasum -a 256 -c -s ||
    ! codesign --verify --deep --strict "$sdk/Sparkle.framework"; then
    curl -fLsS --retry 3 "https://github.com/sparkle-project/Sparkle/releases/download/$sparkleVersion/Sparkle-$sparkleVersion.tar.xz" -o "$work/SDK.tar.xz"
    echo "$archiveHash  $work/SDK.tar.xz" | shasum -a 256 -c
    mkdir "$work/sdk"
    tar -xf "$work/SDK.tar.xz" -C "$work/sdk" ./LICENSE ./Sparkle.framework ./bin/sign_update ./bin/generate_keys
    if [[ -e $sdk || -L $sdk ]]; then mv "$sdk" "$work/old-sdk"; fi
    mv "$work/sdk" "$sdk"
fi

app="$work/$name.app"
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp Locales.json InlineLayout.js DeepSeekHarness.js Antigravity.js Antigravity.sql Sparkline.js Pixel.js GptDragon.webp Companions{,Global,China,ChinaSeed}{,Drool}.webp assets/DeepSeek.png "assets/$name.icns" "$app/Contents/Resources/"
(
    # Match the filename order returned by embed.FS.ReadDir on Windows.
    export LC_ALL=C
    for script in Live2D.js live/*.js; do
        cat "$script"
        echo
    done
) > "$app/Contents/Resources/Live2D.js"
cp "$sdk/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
ditto "$sdk/Sparkle.framework" "$framework"
chmod -R a+rX "$framework" "$app/Contents/Resources/Sparkle-LICENSE.txt"
swiftc -target arm64-apple-macos13.0 -O -warnings-as-errors -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Language.swift Usage.swift DeepSeekHarness.swift Client.swift Bridge.swift Update.swift UpdateInstaller.swift InstallerView.swift main.swift -o "$app/Contents/MacOS/$name"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.touchitvoid.pawpeek</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>趴趴喵 · $name</string>
  <key>CFBundleIconFile</key><string>$name.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>LSMultipleInstancesProhibited</key><true/>
  <key>PulseRepository</key><string>$repo</string>
</dict></plist>
PLIST
plist="$app/Contents/Info.plist"
if [[ -n $repo ]]; then
    plutil -insert SUFeedURL -string "https://github.com/$repo/releases/latest/download/appcast.xml" "$plist"
    plutil -insert SUPublicEDKey -string "$publicKey" "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool true "$plist"
    plutil -insert SURequireSignedFeed -bool true "$plist"
    plutil -insert SURequireFeedBundleIdentifier -bool true "$plist"
    plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$plist"
    plutil -insert SUAllowsPackageUpdates -bool false "$plist"
    plutil -insert SUEnableAutomaticChecks -bool false "$plist"
    plutil -insert SUEnableSystemProfiling -bool false "$plist"
fi
plutil -lint "$plist"
if [[ -n ${MAC_SIGN_IDENTITY:-} ]]; then
    sign=(codesign --force --options runtime --timestamp --sign "$MAC_SIGN_IDENTITY")
    helpers="$framework/Versions/B"
    "${sign[@]}" "$helpers/XPCServices/Installer.xpc"
    "${sign[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
    "${sign[@]}" "$helpers/Autoupdate"
    "${sign[@]}" "$helpers/Updater.app"
    "${sign[@]}" "$framework"
    "${sign[@]}" "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict "$app"
if [[ -e "build/$name.app" ]]; then mv "build/$name.app" "$work/old.app"; fi
mv "$app" "build/$name.app"
echo "$PWD/build/$name.app"
