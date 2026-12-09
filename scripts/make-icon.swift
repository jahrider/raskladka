// Рисует иконку приложения: «Я» и «Z» — буквы на одной клавише.
// Использование: swift scripts/make-icon.swift <папка.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

for (name, px) in sizes {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { continue }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let rect = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.47, blue: 0.96, alpha: 1),
               ending: NSColor(calibratedRed: 0.40, green: 0.24, blue: 0.86, alpha: 1))?.draw(in: path, angle: -90)

    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let big: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: s * 0.40, weight: .heavy),
        .foregroundColor: NSColor.white,
        .paragraphStyle: para,
    ]
    let small: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: s * 0.24, weight: .bold),
        .foregroundColor: NSColor.white.withAlphaComponent(0.75),
        .paragraphStyle: para,
    ]
    ("Я" as NSString).draw(in: NSRect(x: s * 0.14, y: s * 0.27, width: s * 0.44, height: s * 0.5), withAttributes: big)
    ("Z" as NSString).draw(in: NSRect(x: s * 0.52, y: s * 0.16, width: s * 0.3, height: s * 0.32), withAttributes: small)
    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: out.appendingPathComponent(name + ".png"))
    }
}
