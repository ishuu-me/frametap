import AppKit

let icon = NSImage(size: NSSize(width: 1024, height: 1024))
icon.lockFocus()
let body = NSBezierPath(
  roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832), xRadius: 188, yRadius: 188)
NSGradient(
  starting: NSColor(red: 0.21, green: 0.23, blue: 0.32, alpha: 1),
  ending: NSColor(red: 0.045, green: 0.052, blue: 0.09, alpha: 1))!.draw(in: body, angle: 270)
let bezel = NSBezierPath(
  roundedRect: NSRect(x: 207, y: 284, width: 610, height: 456), xRadius: 87, yRadius: 87)
NSColor.white.setStroke()
bezel.lineWidth = 40
bezel.stroke()
NSGradient(starting: .systemPink, ending: .systemRed)!.draw(
  in: NSBezierPath(ovalIn: NSRect(x: 382, y: 382, width: 260, height: 260)), angle: 90)
icon.unlockFocus()
try NSBitmapImageRep(data: icon.tiffRepresentation!)!.representation(using: .png, properties: [:])!
  .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
