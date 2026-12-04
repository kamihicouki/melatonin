#!/bin/zsh
set -euo pipefail
source_dir="${0:A:h}"
release_dir="${1:A}"
mkdir -p "$release_dir"
app="$release_dir/Melatonin.app"
if [[ -e "$app" ]]; then
    print -u2 "出力先に Melatonin.app が存在します。別の出力先を指定してください。"
    exit 1
fi
staging=$(mktemp -d "$release_dir/.melatonin.XXXXXX")
trap 'if [[ -d "$staging" ]]; then /usr/bin/find "$staging" -depth -delete; fi' EXIT
bundle="$staging/Melatonin.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$staging/AppIcon.iconset"
xcrun swiftc -swift-version 5 -target arm64-apple-macos13 -O -whole-module-optimization \
    -import-objc-header "$source_dir/Sources/LidNotifications.h" "$source_dir"/Sources/*.swift \
    -o "$bundle/Contents/MacOS/Melatonin"

icons="$source_dir/Resources/Assets.xcassets/AppIcon.appiconset"
for size in 16 32 128 256 512; do
    cp "$icons/icon-$size.png" "$staging/AppIcon.iconset/icon_${size}x${size}.png"
    cp "$icons/icon-$((size*2)).png" "$staging/AppIcon.iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$staging/AppIcon.iconset" -o "$bundle/Contents/Resources/AppIcon.icns"
for localization in "$source_dir"/Resources/*.lproj; do
    ditto "$localization" "$bundle/Contents/Resources/${localization:t}"
done
cp "$source_dir/AppInfo.plist" "$bundle/Contents/Info.plist"
codesign --force --sign - --options runtime "$bundle"
codesign --verify --strict "$bundle"
mv "$bundle" "$app"
print -r -- "$app"
