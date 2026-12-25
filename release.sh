#!/bin/bash
# Distribution only. Use ./build.sh for ordinary local builds.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd -P)"
value() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
version="$(value "$root/Info.plist" CFBundleShortVersionString)"
build="$(value "$root/Info.plist" CFBundleVersion)"
base="$root/build/release/$version-$build"
archive="$base/MacMode.xcarchive"
fail() { echo "$*" >&2; exit 1; }

prepare() {
    [[ "$1" =~ ^[A-Z0-9]{10}$ ]] || fail "Specify your 10-character Apple team ID."
    [[ ! -e "$archive" ]] || fail "Archive exists. Use submit, or increment the build for a new archive."
    mkdir -p "$base"
    "$root/test.sh" "$root/build/cache"
    "$root/build.sh" "$base/staging"
    local app="$base/staging/MacMode.app"
    codesign --force --sign - --options runtime --timestamp=none "$app"
    codesign --verify --strict --all-architectures "$app"
    case "$(lipo -archs "$app/Contents/MacOS/MacMode")" in
        "arm64 x86_64"|"x86_64 arm64") ;;
        *) fail "Expected a universal MacMode app." ;;
    esac
    python3 - "$app" "$archive" "$1" <<'PY'
import datetime, pathlib, plistlib, sys
app, arc = map(pathlib.Path, sys.argv[1:3])
info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
props = {k: info[k] for k in ('CFBundleIdentifier', 'CFBundleShortVersionString', 'CFBundleVersion')}
props.update(ApplicationPath='Applications/MacMode.app', Architectures=['arm64', 'x86_64'],
             SigningIdentity='-', Team=sys.argv[3])
meta = dict(ApplicationProperties=props, ArchiveVersion=2, Name='MacMode', SchemeName='MacMode',
            CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None))
dest = arc/'Products'/props['ApplicationPath']
dest.parent.mkdir(parents=True)
app.rename(dest)
(arc/'Info.plist').write_bytes(plistlib.dumps(meta))
opts = dict(method='developer-id', destination='upload', signingStyle='automatic', teamID=sys.argv[3])
(arc.parent/'ExportOptions.plist').write_bytes(plistlib.dumps(opts))
PY
    echo "Local archive ready: $archive"
}
verify() {
    local app="$1" info="$1/Contents/Info.plist" arch sig
    [[ "$(value "$info" CFBundleIdentifier)" == com.github.zinfromk.MacMode ]]
    [[ "$(value "$info" CFBundleShortVersionString)" == "$version" ]]
    [[ "$(value "$info" CFBundleVersion)" == "$build" ]]
    codesign --verify --deep --strict --all-architectures --verbose=2 "$app"
    for arch in arm64 x86_64; do
        sig="$(codesign -d --arch "$arch" --verbose=4 "$app" 2>&1)"
        grep -q '^Authority=Developer ID Application:' <<< "$sig"
        grep -q '^Timestamp=' <<< "$sig"
        grep -q 'flags=.*runtime' <<< "$sig"
        if [[ -n "${TEAM_ID:-}" ]]; then
            grep -Fxq "TeamIdentifier=$TEAM_ID" <<< "$sig"
        fi
    done
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
}
case "${1:-}" in
    prepare) prepare "${2:-}" ;;
    submit)
        [[ -f "$archive/Info.plist" ]] || fail "Run prepare first."
        xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$base/ExportOptions.plist" \
            -allowProvisioningUpdates -exportPath "$base/upload"
        ;;
    package)
        sourceArchive="${2:-$archive}"
        TEAM_ID="$(value "$sourceArchive/Info.plist" ApplicationProperties:Team)"
        [[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || fail "Missing archive team."
        mkdir -p "$base"
        temp="$(mktemp -d "$base/.package.XXXXXX")"
        trap 'rm -rf "$temp"' EXIT
        xcodebuild -exportNotarizedApp -archivePath "$sourceArchive" -exportPath "$temp/export"
        app="$temp/export/MacMode.app"
        verify "$app"
        ditto -c -k --keepParent --norsrc "$app" "$temp/MacMode.zip"
        ditto -x -k "$temp/MacMode.zip" "$temp/unpacked"
        verify "$temp/unpacked/MacMode.app"
        mv "$temp/MacMode.zip" "$base/MacMode.zip"
        shasum -a 256 "$base/MacMode.zip"
        ;;
    verify) verify "${2:?Expected path to MacMode.app}" ;;
    *) fail "Usage: $0 prepare TEAM_ID | submit | package [path.xcarchive] | verify path.app" ;;
esac
