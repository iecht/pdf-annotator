#!/bin/sh
# Builds "dist/PDF Annotator.app" (universal) with the Command Line Tools.
set -e
cd "$(dirname "$0")"
APP="dist/PDF Annotator.app"
rm -rf build "$APP"; mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -module-name PDFAnnotator -target $arch-apple-macos26.0 -o build/$arch Sources/*.swift &
  eval "pid_$arch=$!"
done
wait $pid_arm64; wait $pid_x86_64
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# The text recognition plugin travels with the app and is installed from Settings.
mkdir -p "$APP/Contents/Resources/Plugins"
ditto plugins/paddleocr-vl "$APP/Contents/Resources/Plugins/paddleocr-vl"
find "$APP/Contents/Resources/Plugins" -name __pycache__ -prune -exec rm -rf {} +
lipo -create build/arm64 build/x86_64 -output "$APP/Contents/MacOS/PDFAnnotator"
swiftc -swift-version 5 -o build/icon tools/icon.swift
build/icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>PDFAnnotator</string>
  <key>CFBundleIdentifier</key><string>io.github.iecht.pdfannotator</string>
  <key>CFBundleName</key><string>PDF Annotator</string>
  <key>CFBundleDisplayName</key><string>PDF Annotator</string>
  <key>LSHasLocalizedDisplayName</key><true/>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.10.1</string>
  <key>CFBundleVersion</key><string>19</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>PDF</string>
    <key>CFBundleTypeRole</key><string>Editor</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array>
    <key>NSDocumentClass</key><string>PDFAnnotator.PDFFile</string>
  </dict></array>
</dict></plist>
PLIST
codesign --force -s - "$APP"
echo built "$APP"
