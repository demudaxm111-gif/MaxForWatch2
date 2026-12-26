set -euo pipefail
newest=$(ls -d /Applications/Xcode_26*.app 2>/dev/null | sort -V | tail -1 || true)
if [ -n "$newest" ]; then export DEVELOPER_DIR="$newest/Contents/Developer"; fi
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcodebuild -version
swiftc icons.swift -o icons
for app in PocketOS AirConsole; do
  dir="build/$app/Payload/$app.app"
  mkdir -p "$dir"
  ./icons "$app" "$dir"
  if [ "$app" = AirConsole ];then cp AirConsole/*.html "$dir/";fi
  xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -sdk "$sdk" -target arm64-apple-ios16.0 -Xlinker -headerpad -Xlinker 0x6000 "$app"/*.swift -o "$dir/$app"
  plutil -lint "$dir/Info.plist"
  codesign -s - --force --timestamp=none "$dir"
  codesign --verify --strict "$dir"
  (cd "build/$app" && /usr/bin/zip -qr "../../$app-1.0.ipa" Payload)
  unzip -tq "$app-1.0.ipa"
done
