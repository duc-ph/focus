// Draws the picture behind the icons in the disk-image window: an arrow from
// Focus to the Applications folder and one line saying what to do.
// Usage: swift scripts/dmg-background.swift OUT.png
//
// The sizes here go with the window layout in build-dmg.sh: a 600×400 window
// with the Focus icon centred at (150, 170) and Applications at (450, 170),
// measured from the top-left corner.
import AppKit

let width = 600, height = 400, scale = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: width, height: height)  // 2× pixels: sharp on Retina screens
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// A mid-tone background: Finder draws the icon names in white in dark mode
// and black in light mode, and both must stay readable.
NSGradient(starting: NSColor(calibratedRed: 0.47, green: 0.55, blue: 0.66, alpha: 1),
           ending: NSColor(calibratedRed: 0.38, green: 0.46, blue: 0.58, alpha: 1))!
    .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

// AppKit measures from the bottom, Finder from the top.
func fromTop(_ y: CGFloat) -> CGFloat { CGFloat(height) - y }

let white = NSColor.white
white.setStroke()
white.setFill()
let arrowY = fromTop(170)
let shaft = NSBezierPath()
shaft.lineWidth = 8
shaft.lineCapStyle = .round
shaft.move(to: NSPoint(x: 245, y: arrowY))
shaft.line(to: NSPoint(x: 335, y: arrowY))
shaft.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 362, y: arrowY))
head.line(to: NSPoint(x: 328, y: arrowY + 22))
head.line(to: NSPoint(x: 328, y: arrowY - 22))
head.close()
head.lineJoinStyle = .round
head.lineWidth = 6
head.stroke()
head.fill()

let style = NSMutableParagraphStyle()
style.alignment = .center
func caption(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: white.withAlphaComponent(alpha),
        .paragraphStyle: style,
    ]
    (text as NSString).draw(in: NSRect(x: 0, y: fromTop(top) - size * 1.4, width: CGFloat(width), height: size * 1.4),
                            withAttributes: attributes)
}
caption("Drag Focus onto the Applications folder", top: 290, size: 20, weight: .semibold, alpha: 1)
caption("Then open Focus from Applications", top: 322, size: 14, weight: .regular, alpha: 0.85)

NSGraphicsContext.current?.flushGraphics()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
