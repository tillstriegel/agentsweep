#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p .build/Modules
target="$(uname -m)-apple-macosx14.0"
compiler=(swiftc -swift-version 6 -target "$target" -module-cache-path .build/Modules -whole-module-optimization)
core=(Sources/Core/*.swift)
development=(Sources/Development/*.swift)
views=(Sources/App/{Model,Artwork,Components,Overview,Activity,Details,ReviewViews,Panel,Confirmation,DevModel,DevView,DevDetail}.swift)

case "${1:-release}" in
    test)
        "${compiler[@]}" "${core[@]}" Tests/CoreTests.swift -o .build/tests
        .build/tests
        "${compiler[@]}" "${core[@]}" "${development[@]}" Tests/DevTests.swift -o .build/dev-tests
        .build/dev-tests
        ;;
    scan)
        "${compiler[@]}" -O Sources/Core/{Catalog,Directory,Inventory,Rules,Scanner}.swift Tools/Scan.swift -o .build/scan
        .build/scan "${@:2}"
        ;;
    dev-scan)
        "${compiler[@]}" -O "${core[@]}" "${development[@]}" Tools/DevScan.swift -o .build/dev-scan
        .build/dev-scan "${@:2}"
        ;;
    compiler-test)
        "${compiler[@]}" "${core[@]}" "${development[@]}" Tests/CompilerTest.swift -o .build/compiler-test
        .build/compiler-test
        ;;
    preview|screenshots)
        "${compiler[@]}" -D DEV_PREVIEW "${core[@]}" "${development[@]}" "${views[@]}" Tools/Preview.swift -o .build/preview
        if [[ "$1" == screenshots ]]; then
            .build/preview "${2:-.build/Screenshots}" --readme -AppleLocale en_US
        else
            .build/preview "${2:-.build/Previews}"
        fi
        ;;
    menu-test)
        "${compiler[@]}" -D DEV_PREVIEW -D PANEL_TEST "${core[@]}" "${development[@]}" "${views[@]}" Sources/App/AgentSweep.swift \
            Tools/Preview.swift Tests/MenuSmoke.swift -o .build/menu-test
        .build/menu-test
        ;;
    release)
        out="${2:-dist}"
        mkdir -p "$out"
        if [[ -e "$out/AgentSweep.app" || -e "$out/AgentSweep-macOS.zip" ]]; then
            out="$(mktemp -d "$out/build-XXXXXX")"
        fi
        app="$out/AgentSweep.app"
        source scripts/sparkle.sh
        sparkle_prepare
        plutil -lint Info.plist
        "${compiler[@]}" -Osize "${core[@]}" "${development[@]}" Sources/App/*.swift -D APP_UPDATES -F "$SPARKLE_DIR" -framework Sparkle -Xlinker -rpath -Xlinker '@loader_path/../Frameworks' -o .build/AgentSweep
        if [[ ! -f .build/AgentSweep.icns || Sources/App/Artwork.swift -nt .build/AgentSweep.icns || Tools/Icon.swift -nt .build/AgentSweep.icns ]]; then
            "${compiler[@]}" Sources/App/Artwork.swift Tools/Icon.swift -o .build/icon
            .build/icon .build/AgentSweep.iconset
            iconutil --convert icns .build/AgentSweep.iconset --output .build/AgentSweep.icns
        fi
        mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
        cp Info.plist "$app/Contents/Info.plist"
        cp .build/AgentSweep "$app/Contents/MacOS/AgentSweep"
        cp .build/AgentSweep.icns "$app/Contents/Resources/AgentSweep.icns"
        sparkle_embed "$app"
        ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$out/AgentSweep-macOS.zip"
        unzip -tq "$out/AgentSweep-macOS.zip"
        printf 'Built %s and %s\n' "$app" "$out/AgentSweep-macOS.zip"
        ;;
    *)
        echo "Usage: ./build.sh [release [folder] | test | scan [--verify] | dev-scan [--verify|--review] | compiler-test | preview [folder] | screenshots [folder] | menu-test]" >&2
        exit 2
        ;;
esac
