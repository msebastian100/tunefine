import AppKit

func render(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let bounds = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * 0.08, dy: size * 0.08)
    let path = NSBezierPath(roundedRect: bounds, xRadius: size * 0.22, yRadius: size * 0.22)
    NSColor.white.withAlphaComponent(0.92).setFill()
    path.fill()
    NSColor.white.withAlphaComponent(0.35).setStroke()
    path.lineWidth = size * 0.015
    path.stroke()
    let symbol = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)!
    let config = NSImage.SymbolConfiguration(pointSize: size * 0.42, weight: .regular)
    let glyph = symbol.withSymbolConfiguration(config) ?? symbol
    let glyphRect = NSRect(x: size * 0.28, y: size * 0.28, width: size * 0.44, height: size * 0.44)
    NSColor.black.withAlphaComponent(0.78).set()
    glyph.draw(in: glyphRect)
    image.unlockFocus()
    return image
}

func writePNG(_ image: NSImage, to url: URL, pixels: Int) {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff) else { fatalError("icon") }
    let resized = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: resized)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = resized.representation(using: .png, properties: [:]) else { fatalError("png") }
    try! data.write(to: url)
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
writePNG(render(size: 1024), to: root.appendingPathComponent("AppIcon.png"), pixels: 512)
writePNG(render(size: 1024), to: root.appendingPathComponent("AppIcon-2x.png"), pixels: 1024)
