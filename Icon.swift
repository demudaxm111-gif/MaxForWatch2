import AppKit
let img=NSImage(size:NSSize(width:1024,height:1024))
img.lockFocus()
NSGradient(starting:NSColor(red:0.03,green:0.055,blue:0.15,alpha:1),ending:NSColor(red:0.17,green:0.10,blue:0.53,alpha:1))!.draw(in:NSRect(x:0,y:0,width:1024,height:1024),angle:48)
func star(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:NSColor){
 let p=NSBezierPath()
 p.move(to:NSPoint(x:x,y:y+r))
 for i in 0...3 {
  let a=CGFloat(i)*CGFloat.pi/2
  func at(_ u:CGFloat,_ v:CGFloat)->NSPoint{ NSPoint(x:x+r*(u*cos(a)+v*sin(a)),y:y+r*(v*cos(a)-u*sin(a))) }
  p.curve(to:at(1,0),controlPoint1:at(0.13,0.27),controlPoint2:at(0.27,0.13))
 }
 color.setFill();p.fill()
}
let ice=NSColor(red:0.35,green:0.97,blue:0.93,alpha:1)
let bubble=NSBezierPath()
bubble.appendArc(withCenter:NSPoint(x:495,y:519),radius:301,startAngle:67,endAngle:218)
bubble.line(to:NSPoint(x:220,y:183));bubble.line(to:NSPoint(x:385,y:239))
bubble.appendArc(withCenter:NSPoint(x:495,y:519),radius:301,startAngle:249,endAngle:380)
bubble.lineCapStyle = .round;bubble.lineJoinStyle = .round;bubble.lineWidth=57;ice.setStroke();bubble.stroke()
star(490,515,214,.white);star(753,783,108,ice)
img.unlockFocus()
try NSBitmapImageRep(data:img.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Icon.png"))