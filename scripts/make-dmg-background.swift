import AppKit

let width = 680
let height = 420
let scale = 2
let pixelsWide = width * scale
let pixelsHigh = height * scale

let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pixelsWide,
    pixelsHigh: pixelsHigh,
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

let bounds = NSRect(x: 0, y: 0, width: width, height: height)
NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
bounds.fill()

let title = "Fader" as NSString
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
    .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1)
]
title.draw(at: NSPoint(x: 36, y: height - 58), withAttributes: titleAttrs)

let hint = "App nach rechts in Programme ziehen" as NSString
let hintAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .regular),
    .foregroundColor: NSColor(calibratedWhite: 0.38, alpha: 1)
]
hint.draw(at: NSPoint(x: 38, y: height - 82), withAttributes: hintAttrs)

let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 300, y: 188))
arrow.line(to: NSPoint(x: 390, y: 188))
arrow.lineWidth = 3
NSColor(calibratedWhite: 0.62, alpha: 1).setStroke()
arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 376, y: 176))
head.line(to: NSPoint(x: 396, y: 188))
head.line(to: NSPoint(x: 376, y: 200))
head.lineWidth = 3
head.stroke()

NSGraphicsContext.restoreGraphicsState()

let out = URL(fileURLWithPath: CommandLine.arguments[1])
guard let data = bitmap.representation(using: .png, properties: [:]) else { fatalError("png") }
try data.write(to: out)
