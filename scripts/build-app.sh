#!/bin/zsh
# Builds dist.noindex/Sift.app. Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product Sift
app=dist.noindex/Sift.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Library/LaunchAgents" .build/Sift.iconset
cp "$(swift build -c release --show-bin-path)/Sift" "$app/Contents/MacOS/Sift"
swift scripts/icon.swift .build/Sift.iconset
iconutil -c icns .build/Sift.iconset -o "$app/Contents/Resources/Sift.icns"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Sift</string>
<key>CFBundleIdentifier</key><string>local.sift.Sift</string>
<key>CFBundleExecutable</key><string>Sift</string>
<key>CFBundleIconFile</key><string>Sift</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>9.0.1</string>
<key>CFBundleVersion</key><string>14</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
# The low space warning. It does nothing until it is turned on in Sift, which is what hands it to macOS.
cat > "$app/Contents/Library/LaunchAgents/local.sift.Sift.space.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.sift.Sift.space</string>
<key>BundleProgram</key><string>Contents/MacOS/Sift</string>
<key>ProgramArguments</key><array><string>Sift</string><string>--check-space</string></array>
<key>StartInterval</key><integer>10800</integer>
<key>ProcessType</key><string>Background</string>
<key>LowPriorityIO</key><true/>
<key>AssociatedBundleIdentifiers</key><string>local.sift.Sift</string>
</dict></plist>
P
# A steady identity lets macOS keep Full Disk Access across updates. Without it, every build looks like a new app.
identity="Sift Local Signing"
if security find-certificate -c "$identity" >/dev/null 2>&1; then
  codesign --force --sign "$identity" "$app"
else
  echo "No '$identity' key found, so this build will lose Full Disk Access."
  codesign --force --sign - "$app"
fi
echo "Built $PWD/$app"
