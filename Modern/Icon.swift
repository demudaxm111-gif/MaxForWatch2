import AppKit
let img=NSImage(size:NSSize(width:1024,height:1024))
img.lockFocus()
NSGradient(starting:NSColor(red:0.025,green:0.065,blue:0.15,alpha:1),ending:NSColor(red:0.05,green:0.26,blue:0.31,alpha:1))!.draw(in:NSRect(x:0,y:0,width:1024,height:1024),angle:60)
func bubble(_ x:CGFloat,_ y:CGFloat,_ color:NSColor,_ side:CGFloat){
 color.setFill()
 NSBezierPath(roundedRect:NSRect(x:x,y:y,width:456,height:346),xRadius:148,yRadius:148).fill()
 let t=NSBezierPath()
 t.move(to:NSPoint(x:x+228,y:y+100))
 t.line(to:NSPoint(x:x+228+side*156,y:y-58))
 t.line(to:NSPoint(x:x+228+side*151,y:y+122))
 t.close();t.fill()
}
bubble(154,458,.white,-1)
bubble(414,263,NSColor(red:0.22,green:0.91,blue:0.76,alpha:1),1)
NSColor(red:0.04,green:0.11,blue:0.17,alpha:1).setFill()
for x in [525,614,703]{NSBezierPath(ovalIn:NSRect(x:CGFloat(x),y:409,width:56,height:56)).fill()}
img.unlockFocus()
try NSBitmapImageRep(data:img.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"App/Assets.xcassets/AppIcon.appiconset/Icon.png"))
