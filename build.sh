#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
temp="$(mktemp -d "$out/.macmode.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
contents="$temp/MacMode.app/Contents"
icons="$temp/MacMode.iconset"
mkdir -p "$contents/MacOS" "$contents/Resources" "$icons"
cp Info.plist "$contents/"
plutil -lint "$contents/Info.plist"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" MacMode.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size*2))
    sips -z "$double" "$double" MacMode.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/perl pack-icons.pl "$icons" "$contents/Resources/MacMode.icns"
cp -R en.lproj ko.lproj "$contents/Resources/"
for arch in arm64 x86_64; do
    swiftc -target "$arch-apple-macosx13" -O -module-cache-path "$out/cache" -module-name MacMode \
        main.swift Battery.swift SleepTimer.swift Controls.swift HeadsetPolicy.swift AirPods.swift Route.swift Language.swift \
        -framework CoreAudio -framework AppKit -framework IOKit -framework IOBluetooth -framework CoreBluetooth -o "$temp/$arch"
done
lipo -create "$temp/arm64" "$temp/x86_64" -output "$contents/MacOS/MacMode"
codesign --force --sign - --timestamp=none "$temp/MacMode.app"
codesign --verify --deep --strict "$temp/MacMode.app"
if [ -e "$out/MacMode.app" ]; then
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$out/MacMode.app/Contents/Info.plist")" = "com.github.zinfromk.MacMode"
    test ! -L "$out/MacMode.app"
    mv "$out/MacMode.app" "$temp/previous.app"
fi
mv "$temp/MacMode.app" "$out/MacMode.app"
echo "Built $out/MacMode.app"
