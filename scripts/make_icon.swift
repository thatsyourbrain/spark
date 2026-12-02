// Cuts the app icon out of Resources/Art/source-card.png and renders:
//   Resources/AppIcon.icns  (Finder / Notification icon)
//   Resources/Logo.png      (in-app header logo)
// Run from the project root: swift scripts/make_icon.swift && iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

let source = NSImage(contentsOfFile: "Resources/Art/source-card.png")!
let rep = NSBitmapImageRep(data: source.tiffRepresentation!)!
// The rounded-square icon inside the 480×600 presentation card (top-left origin).
let crop = CGRect(x: 80, y: 85, width: 320, height: 320)
let cg = rep.cgImage!.cropping(to: crop)!

func render(canvas: Int, inset: CGFloat) -> NSBitmapImageRep {
    let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
    NSGraphicsContext.current?.imageInterpolation = .high
    let size = CGFloat(canvas)
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.225
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
    NSImage(cgImage: cg, size: crop.size).draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
    return out
}

func write(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// macOS icon grid: 824pt squircle on a 1024 canvas.
let iconset = "build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = pt * scale
    let name = scale == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
    write(render(canvas: px, inset: CGFloat(px) * 100 / 1024), "\(iconset)/\(name)")
}
write(render(canvas: 256, inset: 0), "Resources/Logo.png")
print("ok")
