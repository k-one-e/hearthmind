// Usage: swift make-icon.swift <artwork.png> <out.png>
// Clips square artwork into a macOS-style rounded icon (824px body on a 1024px canvas).
import AppKit
let a = CommandLine.arguments
guard a.count == 3, let art = NSImage(contentsOfFile: a[1]) else { print("usage: make-icon <in> <out>"); exit(1) }
let size = 1024, inset: CGFloat = 100, body = CGRect(x: inset, y: inset, width: 824, height: 824)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let shadow = NSShadow(); shadow.shadowBlurRadius = 20; shadow.shadowOffset = NSSize(width: 0, height: -8)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.set()
let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSColor.black.setFill(); path.fill()
NSShadow().set(); path.addClip()
art.draw(in: body)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
