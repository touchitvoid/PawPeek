#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
name=$(<APP_NAME)
version=$(<VERSION)
repo=${UPDATE_REPOSITORY-$(cat UPDATE_REPOSITORY 2>/dev/null || true)}
[[ $name =~ '^[A-Za-z][A-Za-z0-9-]*$' && $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "Invalid APP_NAME or VERSION" >&2; exit 1; }
if [[ -n $repo ]]; then
    [[ $repo =~ '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$' ]] || { echo "Invalid UPDATE_REPOSITORY" >&2; exit 1; }
fi

mkdir -p build
work=$(mktemp -d "$PWD/build/app.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp InlineLayout.js Pixel.js "assets/$name.icns" "$app/Contents/Resources/"
companions=$(/usr/bin/base64 -i Companions.webp)
printf '\nconst companionArt = "data:image/webp;base64,%s";\n' "$companions" >> "$app/Contents/Resources/Pixel.js"
swiftc -target arm64-apple-macos13.0 -O Usage.swift Client.swift Bridge.swift Update.swift main.swift -o "$app/Contents/MacOS/$name"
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
  <key>LSFileQuarantineEnabled</key><true/>
  <key>LSUIElement</key><true/>
  <key>LSMultipleInstancesProhibited</key><true/>
  <key>PulseRepository</key><string>$repo</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
if [[ -n ${MAC_SIGN_IDENTITY:-} ]]; then
    codesign --force --options runtime --timestamp --sign "$MAC_SIGN_IDENTITY" "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
if [[ -e "build/$name.app" ]]; then mv "build/$name.app" "$work/old.app"; fi
mv "$app" "build/$name.app"
echo "$PWD/build/$name.app"
