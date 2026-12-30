// Draws the app icon: swift icon.swift output.png
import AppKit
let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func c(_ h: Int) -> NSColor { NSColor(red: CGFloat(h >> 16 & 255)/255, green: CGFloat(h >> 8 & 255)/255, blue: CGFloat(h & 255)/255, alpha: 1) }
c(0x050d07).setFill()
NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
func ring(_ a: CGFloat, _ b: CGFloat, _ h: Int) {
  let p = NSBezierPath(); p.lineWidth = 84
  p.appendArc(withCenter: NSPoint(x: S/2, y: S/2), radius: 250, startAngle: 90 - a, endAngle: 90 - b, clockwise: true)
  c(h).setStroke(); p.stroke()
}
ring(4, 222, 0xd97757); ring(230, 332, 0xcfd6da); ring(340, 356, 0x3ddc84)
c(0x2bff66).setFill(); NSRect(x: 478, y: 430, width: 68, height: 164).fill()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
