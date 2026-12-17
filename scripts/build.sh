#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
version="${1:-$(cat VERSION)}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "请使用三段式版本号，如 0.1.1" >&2; exit 1; }
swift_bin="$(xcrun -f swift)"
"$swift_bin" build -c release
bin="$("$swift_bin" build -c release --show-bin-path)"
out="${OUTPUT_DIR:-$PWD/dist}"
mkdir -p "$out"
app="$out/GrokBotSidebar.app"
artifacts=(.build/artifacts/*/Sparkle)
sparkle="${artifacts[0]}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mkdir -p "$app/Contents/Frameworks"
ditto "$bin/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
install -m 755 "$bin/GrokBotSidebar" "$app/Contents/MacOS/GrokBotSidebar"
mkdir -p .build/AppIcon.iconset
"$swift_bin" -sdk "$(xcrun --no-cache --sdk macosx --show-sdk-path)" scripts/icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GrokBotSidebar</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleLocalizations</key><array><string>zh_CN</string></array>
<key>CFBundleName</key><string>GrokBotSidebar</string>
<key>CFBundleDisplayName</key><string>Grok Bot Sidebar</string>
<key>CFBundleIdentifier</key><string>local.martinchen.GrokBotSidebar</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSUIElement</key><true/>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
if [[ -f Updates.plist ]]; then
    repo="$(plutil -extract Repository raw Updates.plist)"
    key="$(plutil -extract PublicKey raw Updates.plist)"
    [[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ && "$repo" != */. && "$repo" != */.. ]] || exit 1
    [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || exit 1
    plist="$app/Contents/Info.plist"
    plutil -insert SUFeedURL -string "https://github.com/$repo/releases/latest/download/appcast.xml" "$plist"
    plutil -insert SUPublicEDKey -string "$key" "$plist"
    plutil -insert SUScheduledCheckInterval -integer 21600 "$plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
    plutil -insert SUAllowsAutomaticUpdates -bool NO "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
    plutil -insert SURequireSignedFeed -bool YES "$plist"
    plutil -insert SURequireFeedBundleIdentifier -bool YES "$plist"
    plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$plist"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$out/GrokBotSidebar-macOS.zip"
echo "$app"
