// Draws Sleight's app icon (decision 4B-2) and writes it into the app's asset catalog.
// Run from the repo root:  swift tools/make_icon.swift
//
// In the family of Hearsay's icon (Grimm's TOOL 01 before Sleight took the number; its
// tools/make_icon.py): a black squircle (superellipse, n = 5, 824 px in a 1024 canvas), white
// shapes, the house red axis from top to bottom. Here the white shape is a mouse; the axis is its
// seam and the wheel is a red block on the axis. Colours are the design system's house tokens.
import AppKit

let canvas: CGFloat = 1024, inset: CGFloat = 100, body: CGFloat = 824
let houseBlack = CGColor(srgbRed: 0x0b / 255, green: 0x0b / 255, blue: 0x0b / 255, alpha: 1)
let houseWhite = CGColor(srgbRed: 0xf2 / 255, green: 0xf0 / 255, blue: 0xea / 255, alpha: 1)
let houseRed = CGColor(srgbRed: 0xe8 / 255, green: 0, blue: 0x0b / 255, alpha: 1)

/// The squircle outline, the same curve as Hearsay's.
func squircle(_ c: CGContext) {
    let centre = inset + body / 2, a = body / 2, n: CGFloat = 5
    for i in 0...600 {
        let t = 2 * CGFloat.pi * CGFloat(i) / 600
        let p = CGPoint(x: centre + a * copysign(pow(abs(cos(t)), 2 / n), cos(t)),
                        y: centre + a * copysign(pow(abs(sin(t)), 2 / n), sin(t)))
        i == 0 ? c.move(to: p) : c.addLine(to: p)
    }
    c.closePath()
}

/// The icon at full size, 1024 px. y grows downward, as in Hearsay's script.
func drawIcon() -> CGImage {
    let c = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: canvas)
    c.scaleBy(x: 1, y: -1)
    squircle(c); c.setFillColor(houseBlack); c.fillPath()
    squircle(c); c.clip()

    // The mouse: a white capsule, a little below centre.
    let mouseW: CGFloat = 360, mouseH: CGFloat = 540
    let mouse = CGRect(x: 512 - mouseW / 2, y: 512 - mouseH / 2 + 20, width: mouseW, height: mouseH)
    c.addPath(CGPath(roundedRect: mouse, cornerWidth: mouseW / 2, cornerHeight: mouseW / 2, transform: nil))
    c.setFillColor(houseWhite); c.fillPath()
    // The axis: red, top to bottom of the squircle, the mouse's seam.
    c.setFillColor(houseRed)
    c.fill(CGRect(x: 512 - 7, y: inset, width: 14, height: body))
    // The wheel: a red block on the axis.
    c.fill(CGRect(x: 512 - 22, y: mouse.minY + 70, width: 44, height: 130))
    return c.makeImage()!
}

/// macOS app icon sizes: 16, 32, 128, 256, 512 points, each at 1x and 2x.
let sizes: [(points: Int, scale: Int)] = [16, 32, 128, 256, 512].flatMap { [($0, 1), ($0, 2)] }
let folder = URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

let master = NSImage(cgImage: drawIcon(), size: NSSize(width: canvas, height: canvas))
var entries: [String] = []
for (points, scale) in sizes {
    let pixels = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    entries.append("""
        { "filename" : "\(name)", "idiom" : "mac", "scale" : "\(scale)x", "size" : "\(points)x\(points)" }
    """)
}
let contents = "{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
try contents.write(to: folder.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
try "{\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
    .write(to: folder.deletingLastPathComponent().appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Wrote \(sizes.count) sizes to \(folder.path)")
