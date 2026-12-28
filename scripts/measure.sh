#!/bin/zsh
# Measures speed and power use: ./scripts/measure.sh [idle seconds] [rounds]
# Builds a test copy under its own name, signed ad hoc, with made-up data and an empty home folder. Nothing real is read or changed.
# Keep its window in view, and leave the Mac alone while it runs.
set -euo pipefail
cd "${0:A:h}/.."
idle=${1:-60} rounds=${2:-3}
work=$(mktemp -d); home="$work/sift-measure-home"; result="$work/result.txt"
trap 'rm -rf "$work"' EXIT
mkdir -p "$home/Library" "$work/src"
cp -R Package.swift Sources "$work/src/"
cp scripts/measure/MadeUp.swift "$work/src/Sources/SiftCore/"
cp scripts/measure/Measure.swift "$work/src/Sources/Sift/"
sed -i '' 's/RootView(model: model)/RootView(model: model).onAppear { Measure.run(model) }/' "$work/src/Sources/Sift/Main.swift"
swift build -c release --product Sift --package-path "$work/src" > "$work/build.txt" 2>&1 || { tail -20 "$work/build.txt"; exit 1; }
app="$work/Sift Measure.app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path --package-path "$work/src")/Sift" "$app/Contents/MacOS/Sift"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Sift Measure</string>
<key>CFBundleIdentifier</key><string>local.sift.Measure</string>
<key>CFBundleExecutable</key><string>Sift</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$app" 2> /dev/null
open -n --env CFFIXED_USER_HOME="$home" --env MEASURE_OUT="$result" --env MEASURE_ROUNDS="$rounds" "$app" --args "$idle"
for _ in $(seq $((240 + idle))); do [ -f "$result" ] && break; sleep 1; done
if [ -f "$result" ]; then cat "$result"; else cat "$result.part" 2>/dev/null; echo "The test copy ended early."; exit 1; fi
