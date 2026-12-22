set -eo pipefail
sdk=$PWD/iPhoneOS9.3.sdk
# This SDK omits liblaunch, an unused re-export. Keep symbol checking enabled.
sed -i '' 's|/usr/lib/system/liblaunch.dylib, ||' "$sdk/usr/lib/libSystem.B.tbd"
mkdir -p Payload/Ryadom.app
out=Payload/Ryadom.app/Ryadom
for arch in armv7 arm64; do
xcrun clang -target "$arch"-apple-ios9.0 -isysroot "$sdk" -fobjc-arc -fno-objc-exceptions -fno-exceptions -fblocks -Os -Werror=unguarded-availability -Wno-deprecated-declarations -c main.m -o main.o
file main.o
linker=$(xcrun -f ld-classic || xcrun -f ld)
"$linker" -arch "$arch" -syslibroot "$sdk" -ios_version_min 9.0 -pie -o "$arch.slice" main.o -lSystem -lobjc -framework Foundation -framework UIKit -framework MultipeerConnectivity -framework AVFoundation -framework CoreGraphics -framework ImageIO -framework QuartzCore -framework AudioToolbox -framework CoreFoundation -framework CoreVideo -framework CoreMedia -framework CoreImage
done
xcrun lipo -create armv7.slice arm64.slice -output "$out"
chmod 755 "$out"
file "$out"
otool -l "$out" | grep -A4 -E 'VERSION_MIN_IPHONEOS|BUILD_VERSION'
cat > check.m <<'EOF'
#import <Foundation/Foundation.h>
static BOOL prefix9(NSData *d,const char *prefix){const uint8_t *b=d.bytes;return d.length>=3&&b[0]==(uint8_t)prefix[0]&&b[1]==(uint8_t)prefix[1]&&b[2]==(uint8_t)prefix[2];}
static id thumb(NSData *d){return d;}
EOF
sed -n '/^static NSString \*str(/,/^static UIColor/{ /^static UIColor/!p; }' main.m >>check.m
sed -n '/^static NSData \*blob(/,/^@interface Pad/{ /^@interface Pad/!p; }' main.m >>check.m
cat >>check.m <<'EOF'
int main(){@autoreleasepool{
 NSArray *input=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@"in.json"] options:0 error:nil];
 if(input.count!=5)return 1;
 for(NSDictionary *m in input)if(!valid(m)){NSLog(@"Invalid test packet %@",m[@"body"]);return 2;}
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
cat > audio.c <<'EOF'
#include "voice.h"
#include <stdio.h>
#include <math.h>
int main(){
 Predictor e={0,0};int16_t in[160],out[160];uint8_t b[83];FILE *f=fopen("encoded.bin","wb");
 for(int n=0;n<50;n++){
 for(int j=0;j<160;j++)in[j]=(int16_t)(15000*sin((160*n+j)*.164));
 enc(&e,in,b);fwrite(b,1,83,f);if(!dec(b,out))return 1;
 }
 fclose(f);b[2]=89;if(dec(b,out))return 2;return 0;
}
EOF
xcrun clang audio.c -o audio
./audio
sed '/^struct VoiceFrame/,$d' Modern/App/VoiceCodec.swift >audio.swift
cat >>audio.swift <<'EOF'
let data=try Data(contentsOf:URL(fileURLWithPath:"encoded.bin"))
var mse=0.0
for n in 0..<50{
 let x=SpeechCodec.decode(data.subdata(in:n*83..<(n+1)*83))!
 for j in 0..<160{
 let diff=Double(x[j])-15000*sin(Double(160*n+j)*0.164)/32768
 mse+=diff*diff
 }
}
precondition(sqrt(mse/8000)<0.04)
print("PASS: 50 C codec frames decoded in iPhone Swift, RMS error",sqrt(mse/8000))
EOF
swift audio.swift
swift Icon.swift
python3 package.py
plutil -lint Payload/Ryadom.app/Info.plist
zip -qr Ryadom-iPad-9.ipa Payload
shasum -a 256 Ryadom-iPad-9.ipa
