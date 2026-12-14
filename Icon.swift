import AppKit
let picture = NSImage(size:NSSize(width:1024,height:1024))
picture.lockFocus()
NSGradient(starting:NSColor(red:0.02,green:0.04,blue:0.10,alpha:1),ending:NSColor(red:0.02,green:0.31,blue:0.29,alpha:1))!.draw(in:NSRect(x:0,y:0,width:1024,height:1024),angle:60)
func star(_ x:Double,_ y:Double,_ r:Double) {
 let p = NSBezierPath()
 p.move(to:NSPoint(x:x,y:y+r))
 for i in 1...4 {
  let a = Double(i)*Double.pi/2
  p.curve(to:NSPoint(x:x+r*sin(a),y:y+r*cos(a)),controlPoint1:NSPoint(x:x-r*0.2*cos(a),y:y+r*0.2*sin(a)),controlPoint2:NSPoint(x:x+r*0.2*sin(a),y:y+r*0.2*cos(a)))
 }
 NSColor(red:0.42,green:1,blue:0.87,alpha:1).setFill()
 p.fill()
}
star(475,455,350)
star(725,735,126)
star(300,764,66)
picture.unlockFocus()
try NSBitmapImageRep(data:picture.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Icon.png"))
