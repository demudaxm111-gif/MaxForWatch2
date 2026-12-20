import AppKit
let img = NSImage(size:NSSize(width:1024,height:1024))
img.lockFocus()
NSGradient(starting:NSColor(red:0.9,green:0.02,blue:0.27,alpha:1),ending:NSColor(red:1,green:0.38,blue:0.12,alpha:1))!.draw(in:NSRect(x:0,y:0,width:1024,height:1024),angle:65)
NSColor.white.setStroke()
let p=NSBezierPath()
p.move(to:NSPoint(x:420,y:325))
p.line(to:NSPoint(x:420,y:699))
p.line(to:NSPoint(x:722,y:512))
p.close()
p.lineJoinStyle = .round
p.lineWidth=54
p.stroke()
NSColor.white.setFill()
p.fill()
let arc=NSBezierPath()
arc.appendArc(withCenter:NSPoint(x:512,y:512),radius:359,startAngle:42,endAngle:318)
arc.lineWidth=46
arc.lineCapStyle = .round
arc.stroke()
img.unlockFocus()
try NSBitmapImageRep(data:img.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Icon.png"))
