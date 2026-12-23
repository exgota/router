// Draws Resources/AppIcon.icns: two speaker rows on the panel's green, with one app moving between
// them. Run with: swift scripts/draw_icon.swift
import AppKit

func draw(_ size: CGFloat) -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let scale = NSAffineTransform()
    scale.scale(by: size / 1024)
    scale.concat()

    func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    color(0x171D19).setFill()
    plate.fill()
    color(0x353B37).setStroke()
    plate.lineWidth = 6
    plate.stroke()

    // Two speakers.
    for y in [642.0, 382.0] as [CGFloat] {
        color(0xA3AAA5).setStroke()
        let box = NSBezierPath(roundedRect: NSRect(x: 212, y: y - 92, width: 132, height: 184), xRadius: 34, yRadius: 34)
        box.lineWidth = 24
        box.stroke()
        color(0xA3AAA5).setFill()
        NSBezierPath(ovalIn: NSRect(x: 262, y: y + 34, width: 32, height: 32)).fill()
        let cone = NSBezierPath(ovalIn: NSRect(x: 244, y: y - 56, width: 68, height: 68))
        cone.lineWidth = 20
        cone.stroke()
    }
    color(0x2F3632).setFill()
    NSRect(x: 212, y: 508, width: 600, height: 8).fill()

    // The gap it left, and the app on its way to the other speaker.
    color(0x3A423D).setStroke()
    let gap = NSBezierPath(roundedRect: NSRect(x: 652, y: 562, width: 160, height: 160), xRadius: 42, yRadius: 42)
    gap.lineWidth = 14
    gap.stroke()
    let turn = NSAffineTransform()
    turn.translateX(by: 650, yBy: 392)
    turn.rotate(byDegrees: 9)
    turn.concat()
    color(0x8873F5).setFill()
    NSBezierPath(roundedRect: NSRect(x: -94, y: -94, width: 188, height: 188), xRadius: 50, yRadius: 50).fill()
    NSGraphicsContext.restoreGraphicsState()
    return image.representation(using: .png, properties: [:])!
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpeakerRouter.iconset")
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! draw(CGFloat(size)).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(CGFloat(size * 2)).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let convert = Process()
convert.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
convert.arguments = ["-c", "icns", folder.path, "-o", "Resources/AppIcon.icns"]
try! convert.run()
convert.waitUntilExit()
