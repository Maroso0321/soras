#!/bin/zsh
# Liquid Glass 시연 앱을 만든다: ./build.sh  (결과: 이 폴더의 "Glass Demo.app")
set -e
cd "$(dirname "$0")"
APP="Glass Demo.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
swiftc -O -target arm64-apple-macos26.0 -parse-as-library main.swift -o "$APP/Contents/MacOS/GlassDemo"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GlassDemo</string>
<key>CFBundleIdentifier</key><string>app.selucid.glassdemo</string>
<key>CFBundleName</key><string>Glass Demo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign -s - --force "$APP" 2>/dev/null
echo "built $APP"
