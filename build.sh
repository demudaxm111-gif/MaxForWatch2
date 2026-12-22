set -eo pipefail
sdk=$PWD/iPhoneOS9.3.sdk
# This SDK omits liblaunch, an unused re-export. Keep symbol checking enabled.
sed -i '' 's|/usr/lib/system/liblaunch.dylib, ||' "$sdk/usr/lib/libSystem.B.tbd"
mkdir -p Payload/Ryadom.app
out=Payload/Ryadom.app/Ryadom
xcrun clang -target armv7-apple-ios9.0 -isysroot "$sdk" -fobjc-arc -fblocks -Os -Werror=unguarded-availability -Wno-deprecated-declarations -c main.m -o main.o
file main.o
linker=$(xcrun -f ld-classic || xcrun -f ld)
"$linker" -arch armv7 -syslibroot "$sdk" -ios_version_min 9.0 -pie -o "$out" main.o -lSystem -lobjc -framework Foundation -framework UIKit -framework MultipeerConnectivity -framework AVFoundation -framework CoreGraphics -framework ImageIO -framework QuartzCore
file "$out"
otool -l "$out" | grep -A4 -E 'VERSION_MIN_IPHONEOS|BUILD_VERSION'
swift Icon.swift
python3 package.py
plutil -lint Payload/Ryadom.app/Info.plist
zip -qr Ryadom-iPad-9.ipa Payload
shasum -a 256 Ryadom-iPad-9.ipa
