set -eo pipefail
sdk=$PWD/iPhoneOS9.3.sdk
# This SDK omits liblaunch, an unused re-export. Keep symbol checking enabled.
sed -i '' 's|/usr/lib/system/liblaunch.dylib, ||' "$sdk/usr/lib/libSystem.B.tbd"
mkdir -p Payload/Ryadom.app
out=Payload/Ryadom.app/Ryadom
xcrun clang -target armv7-apple-ios9.0 -isysroot "$sdk" -fobjc-arc -fblocks -Os -Werror=unguarded-availability -Wno-deprecated-declarations -c main.m -o main.o
file main.o
linker=$(xcrun -f ld-classic || xcrun -f ld)
"$linker" -arch armv7 -syslibroot "$sdk" -ios_version_min 9.0 -pie -o "$out" main.o -lSystem -lobjc -framework Foundation -framework UIKit -framework MultipeerConnectivity -framework AVFoundation -framework CoreGraphics -framework ImageIO -framework QuartzCore -framework AudioToolbox -framework CoreFoundation
file "$out"
otool -l "$out" | grep -A4 -E 'VERSION_MIN_IPHONEOS|BUILD_VERSION'
cat > check.m <<'EOF'
#import <Foundation/Foundation.h>
static BOOL prefix9(NSData *d,const char *prefix){const uint8_t *b=d.bytes;return d.length>=3&&b[0]==prefix[0]&&b[1]==prefix[1]&&b[2]==prefix[2];}
static BOOL thumb(NSData *d){return d.length>0;}
EOF
sed -n '/^static NSString \*str(/,/^static UIColor/{ /^static UIColor/!p; }' main.m >>check.m
sed -n '/^static NSData \*blob(/,/^@interface Pad/{ /^@interface Pad/!p; }' main.m >>check.m
cat >>check.m <<'EOF'
int main(){@autoreleasepool{
 NSArray *input=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@"in.json"] options:0 error:nil];
 if(input.count!=5)return 1;
 for(NSDictionary *m in input)if(!valid(m))return 2;
 if(winner(game(input[4])[@"moves"])!=1||winner(@[@1,@1])!=-1||winner(@[@9])!=-1||valid(@{}))return 3;
 NSMutableArray *out=[input mutableCopy];
 out[1]=@{@"ack":@YES,@"id":input[0][@"id"],@"body":@""};
 [[NSJSONSerialization dataWithJSONObject:out options:0 error:nil] writeToFile:@"result.json" atomically:YES];
 NSLog(@"PASS: Swift to Objective-C, moves and invalid packets");
}return 0;}
EOF
swift Check.swift
xcrun clang -fobjc-arc -framework Foundation check.m -o check
./check
swift Check.swift verify
swift Icon.swift
python3 package.py
plutil -lint Payload/Ryadom.app/Info.plist
zip -qr Ryadom-iPad-9.ipa Payload
shasum -a 256 Ryadom-iPad-9.ipa
