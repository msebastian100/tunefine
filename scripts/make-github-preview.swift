import AppKit

let width = 1280
let height = 640
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let iconURL = URL(fileURLWithPath: CommandLine.arguments[2])
let popupURL = URL(fileURLWithPath: CommandLine.arguments[3])
let outURL = URL(fileURLWithPath: CommandLine.arguments[4])

guard let icon = NSImage(contentsOf: iconURL), let popup = NSImage(contentsOf: popupURL) else {
    fputs("Bild fehlt.\n", stderr)
    exit(1)
}

let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
bitmap.size = NSSize(width: width, height: height)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let context = NSGraphicsContext.current!.cgContext

let bounds = CGRect(x: 0, y: 0, width: width, height: height)
let colors = [
    CGColor(red: 0.10, green: 0.13, blue: 0.20, alpha: 1),
    CGColor(red: 0.16, green: 0.18, blue: 0.28, alpha: 1),
    CGColor(red: 0.28, green: 0.16, blue: 0.12, alpha: 1)
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: CGPoint(x: width, y: 0), options: [])

let iconSize: CGFloat = 196
let iconRect = CGRect(x: 78, y: (CGFloat(height) - iconSize) / 2 + 36, width: iconSize, height: iconSize)
context.saveGState()
let iconClip = CGPath(roundedRect: iconRect.insetBy(dx: iconSize * 0.04, dy: iconSize * 0.04), cornerWidth: iconSize * 0.22, cornerHeight: iconSize * 0.22, transform: nil)
context.addPath(iconClip)
context.clip()
icon.draw(in: iconRect)
context.restoreGState()

let title = "Fader" as NSString
title.draw(at: NSPoint(x: 312, y: 392), withAttributes: [
    .font: NSFont.systemFont(ofSize: 64, weight: .bold),
    .foregroundColor: NSColor.white
])

let subtitle = "Lautstärke, Geräte und Equalizer\nin der Menüleiste." as NSString
let subtitleRect = CGRect(x: 316, y: 250, width: 460, height: 120)
subtitle.draw(in: subtitleRect, withAttributes: [
    .font: NSFont.systemFont(ofSize: 28, weight: .medium),
    .foregroundColor: NSColor.white.withAlphaComponent(0.78),
    .paragraphStyle: {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return style
    }()
])

let meta = "macOS 15  ·  Apple Silicon und Intel" as NSString
meta.draw(at: NSPoint(x: 316, y: 214), withAttributes: [
    .font: NSFont.systemFont(ofSize: 16, weight: .regular),
    .foregroundColor: NSColor.white.withAlphaComponent(0.48)
])

let popupHeight: CGFloat = 500
let popupWidth = popupHeight * (popup.size.width / popup.size.height)
let popupRect = CGRect(x: CGFloat(width) - popupWidth - 78, y: (CGFloat(height) - popupHeight) / 2, width: popupWidth, height: popupHeight)
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
shadow.shadowOffset = NSSize(width: 0, height: -18)
shadow.shadowBlurRadius = 36
shadow.set()
let card = NSBezierPath(roundedRect: popupRect, xRadius: 22, yRadius: 22)
NSColor.black.withAlphaComponent(0.01).setFill()
card.fill()
context.saveGState()
context.addPath(card.cgPath)
context.clip()
popup.draw(in: popupRect)
context.restoreGState()
NSColor.white.withAlphaComponent(0.16).setStroke()
card.lineWidth = 1
card.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let data = bitmap.representation(using: .png, properties: [:]) else {
    fputs("PNG fehlgeschlagen.\n", stderr)
    exit(1)
}
try data.write(to: outURL)
print(outURL.path)
