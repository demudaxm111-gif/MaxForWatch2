import AppKit
let name = CommandLine.arguments[1], out = URL(fileURLWithPath: CommandLine.arguments[2])
let pad = name == "AirConsole"
let art = NSImage(size: NSSize(width: 1024,height:1024))
art.lockFocus()
let rect = NSRect(x:0,y:0,width:1024,height:1024)
let dark = NSColor(calibratedRed:0.045,green:0.055,blue:0.11,alpha:1)
let lime = NSColor(calibratedRed:0.77,green:1,blue:0.29,alpha:1)
let blue = NSColor(calibratedRed:0.19,green:0.32,blue:1,alpha:1)
NSGradient(starting:pad ? dark : blue,ending:pad ? .black : .systemTeal)!.draw(in:rect,angle:70)
func box(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ radius:Double,_ c:NSColor){
 c.setFill()
 NSBezierPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),xRadius:radius,yRadius:radius).fill()
}
if pad {
 box(121,300,782,424,201,lime)
 box(215,483,191,58,24,dark);box(282,416,58,191,24,dark)
 box(596,418,93,93,46,dark);box(718,521,93,93,46,dark)
 box(402,240,220,135,64,.black)
} else {
 box(157,290,575,480,100,NSColor.white.withAlphaComponent(0.48))
 box(282,200,575,480,100,.white)
 box(348,557,62,62,31,blue);box(436,557,62,62,31,blue)
 box(346,296,383,52,26,blue)
}
art.unlockFocus()
for n in [120,152,167,180,1024] {
 let bmp=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 NSGraphicsContext.saveGraphicsState()
 NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bmp)
 art.draw(in:NSRect(x:0,y:0,width:n,height:n))
 NSGraphicsContext.restoreGraphicsState()
 try bmp.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("Icon\(n).png"))
}
let orientations=["UIInterfaceOrientationPortrait","UIInterfaceOrientationLandscapeLeft","UIInterfaceOrientationLandscapeRight","UIInterfaceOrientationPortraitUpsideDown"]
let icons:[String:Any]=["CFBundlePrimaryIcon":["CFBundleIconFiles":["Icon120","Icon180","Icon152","Icon167"]]]
var info:[String:Any]=["CFBundleIdentifier":"local.orbitlab."+name.lowercased(),"CFBundleExecutable":name,"CFBundleName":name,"CFBundleDisplayName":name,"CFBundlePackageType":"APPL","CFBundleInfoDictionaryVersion":"6.0","CFBundleVersion":"1","CFBundleShortVersionString":"1.0","CFBundleDevelopmentRegion":"ru","CFBundleIcons":icons,"CFBundleIcons~ipad":icons,"MinimumOSVersion":"16.0","UIDeviceFamily":[1,2],"LSRequiresIPhoneOS":true,"CFBundleSupportedPlatforms":["iPhoneOS"],"UILaunchScreen":[String:Any](),"UISupportedInterfaceOrientations":orientations,"UISupportedInterfaceOrientations~ipad":orientations]
if pad {
 info["CFBundleShortVersionString"]="2.0";info["CFBundleVersion"]="2"
 info["NSLocalNetworkUsageDescription"]="Подключение телевизора и второго игрока по Wi-Fi."
 info["NSMotionUsageDescription"]="Управление движением с помощью наклона телефона."
}
try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:out.appendingPathComponent("Info.plist"))
