// Draws the app icon: swift scripts/icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(red: 0.16, green: 0.13, blue: 0.30, alpha: 1),
               ending: NSColor(red: 0.42, green: 0.32, blue: 0.86, alpha: 1))!.draw(in: tile, angle: 90)

    // Whiskers
    NSColor(white: 1, alpha: 0.55).setStroke()
    for side in [-1.0, 1.0] {
        for (start, end) in [(560.0, 640.0), (500.0, 500.0), (440.0, 360.0)] {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 512 + side * 190, y: start))
            line.curve(to: NSPoint(x: 512 + side * 345, y: end), controlPoint1: NSPoint(x: 512 + side * 240, y: start + (end - start) * 0.2),
                       controlPoint2: NSPoint(x: 512 + side * 300, y: start + (end - start) * 0.6))
            line.lineWidth = 20
            line.lineCapStyle = .round
            line.stroke()
        }
    }
    // Mouse body
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 352, y: 252, width: 320, height: 520), xRadius: 160, yRadius: 160).fill()
    // Wheel
    NSColor(red: 1.0, green: 0.45, blue: 0.55, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 486, y: 572, width: 52, height: 120), xRadius: 26, yRadius: 26).fill()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appending(path: "icon_\(size)x\(size)@2x.png"))
}
