#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
name="AppShelf"
bundle="${APPSHELF_BUNDLE:-$PWD/dist/应用架.app}"
binary="$bundle/Contents/MacOS/$name"
identifier="local.appshelf.desktop"
if [[ "$mode" != "--package" ]]; then
    /usr/bin/pkill -x "$name" >/dev/null 2>&1 || true
fi
config="${CONFIGURATION:-debug}"
swift build -c "$config" --product "$name"
source_binary="$(swift build -c "$config" --show-bin-path)/$name"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
if [[ ! -f .build/AppIcon.icns || script/Icon.swift -nt .build/AppIcon.icns ]]; then
    swift script/Icon.swift .build/AppIcon.iconset
    iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
mkdir -p "$bundle/Contents/Resources/PromoSite"
cp Sources/AppShelf/PromoSite/{index.html,style.css,app.js} "$bundle/Contents/Resources/PromoSite/"
mkdir -p "$bundle/Contents/Resources/CampaignResources"
cp Sources/AppShelf/CampaignResources/* "$bundle/Contents/Resources/CampaignResources/"
mkdir -p "$bundle/Contents/Resources/StoreCreative"
cp script/StoreCreative/*.cjs script/StoreCreative/package{,-lock}.json "$bundle/Contents/Resources/StoreCreative/"
cp -f "$source_binary" "$binary"
chmod +x "$binary"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleName</key><string>应用架</string>
<key>CFBundleDisplayName</key><string>应用架</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleShortVersionString</key><string>1.13.0</string>
<key>CFBundleVersion</key><string>17</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleLocalizations</key><array><string>zh_CN</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSDocumentsFolderUsageDescription</key><string>扫描你选中的工程，显示项目和 Git 状态。</string>
<key>NSDesktopFolderUsageDescription</key><string>读取你选择的项目目录和图标。</string>
</dict></plist>
PLIST
/usr/bin/codesign --force -s - --identifier "$identifier" "$bundle"
launch_app() { /usr/bin/open -n "$bundle"; }
case "$mode" in
    run) launch_app ;;
    --verify) launch_app; sleep 1; pgrep -x "$name" >/dev/null ;;
    --debug) lldb -- "$binary" ;;
    --logs) launch_app; /usr/bin/log stream --info --style compact --predicate "process == \"$name\"" ;;
    --telemetry) launch_app; /usr/bin/log stream --info --style compact --predicate "subsystem == \"$identifier\"" ;;
    --package) printf '%s\n' "$bundle" ;;
    *) echo "usage: $0 [run|--verify|--debug|--logs|--telemetry|--package]" >&2; exit 2 ;;
esac
