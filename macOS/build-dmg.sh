#!/bin/zsh
set -eu

if [[ $# -ne 2 || "$(uname -m)" != arm64 ]]; then
  print -u2 '사용법(Apple Silicon): zsh macOS/build-dmg.sh <독립 실행형 Python 3.12 폴더> <출력.dmg>'
  exit 1
fi
python_dir=${1:A}
output=${2:A}
[[ -x "$python_dir/bin/python3.12" ]]
[[ ! -e "$output" ]]
cd "${0:A:h}/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/image/PulseDeck.app/Contents"
server="$app/Resources/server"
mkdir -p "$app/MacOS" "$server/tools" "$server/Plugins" "$stage/AppIcon.iconset"
cp macOS/Info.plist "$app/"
cp Start.command Stop.command "$server/"
cp tools/devices.py tools/live.py tools/processes.py tools/quota-input.py "$server/tools/"
cp -R Plugins/. "$server/Plugins/"
ditto "$python_dir" "$server/python"
MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --locked
cp target/release/pulsedeck "$server/"
xcrun --sdk macosx swiftc -O -target arm64-apple-macos14 tools/Launcher.swift -o "$server/tools/Launcher"
xcrun --sdk macosx swiftc -O -target arm64-apple-macos14 macOS/PulseDeckMac.swift \
  iPad/PulseDeck.swiftpm/Sources/EnrollmentQR.swift -o "$app/MacOS/PulseDeck"

icon=iPad/PulseDeck.swiftpm/Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$icon" --out "$stage/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$icon" --out "$stage/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Resources/AppIcon.icns"
codesign --force --sign - "$stage/image/PulseDeck.app"
codesign --verify --deep --strict "$stage/image/PulseDeck.app"
ln -s /Applications "$stage/image/Applications"
hdiutil create -volname PulseDeck -srcfolder "$stage/image" -format UDZO "$output"
hdiutil verify "$output"
