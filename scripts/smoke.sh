#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
xcrun swift build
d="$(xcrun swift build --show-bin-path)"
objects=("$d/BotCore.o")
if [[ ! -f "${objects[0]}" ]]; then
    objects=("$d"/BotCore.build/*.swift.o)
fi
xcrun swiftc -sdk "$(xcrun --no-cache --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macos13.0" \
    -F "$d" -Xlinker -rpath -Xlinker "$d" -I "$d" -I "$d/Modules" "${objects[@]}" Sources/GrokBotSidebar/{Sidebar,Faces,Desktop,App,Updates}.swift \
    Tests/SidebarSmoke/main.swift -o .build/sidebar-smoke
.build/sidebar-smoke
