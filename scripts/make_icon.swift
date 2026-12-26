// Draws the app icon (1024x1024 PNG). Usage: swift make_icon.swift out.png
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let rect = NSRect(x: 100, y: 100, width: size - 200, height: size - 200)
let tile = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(calibratedRed: 0.16, green: 0.10, blue: 0.22, alpha: 1),
                    NSColor(calibratedRed: 0.62, green: 0.22, blue: 0.10, alpha: 1)])!
    .draw(in: tile, angle: -90)

// Crescent: the part of the big circle that the second circle does not cover.
let moon = NSBezierPath(ovalIn: NSRect(x: 272, y: 272, width: 480, height: 480))
let cutout = NSBezierPath(rect: NSRect(x: 0, y: 0, width: size, height: size))
cutout.appendOval(in: NSRect(x: 412, y: 362, width: 420, height: 420))
cutout.windingRule = .evenOdd
cutout.addClip()
NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.50, alpha: 1).setFill()
moon.fill()
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
