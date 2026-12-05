// Draws the app icon: a green rounded square with a rising chart. Writes a 1024 px PNG to the path given.
// Used by scripts/make-icon.sh; run that rather than this directly.
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "icon_1024.png"
let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()

// macOS icon grid: the shape sits inside an 824 px square with ~185 px corners, leaving room for the shadow.
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor(calibratedRed: 0.10, green: 0.42, blue: 0.30, alpha: 1).setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.66, blue: 0.47, alpha: 1),
                    NSColor(calibratedRed: 0.07, green: 0.36, blue: 0.27, alpha: 1)])!
    .draw(in: shape, angle: -90)

// Faint ledger rules.
NSColor.white.withAlphaComponent(0.10).setStroke()
for i in 1...4 {
    let y = rect.minY + rect.height * CGFloat(i) / 5
    let p = NSBezierPath(); p.lineWidth = 6
    p.move(to: NSPoint(x: rect.minX + 90, y: y)); p.line(to: NSPoint(x: rect.maxX - 90, y: y)); p.stroke()
}

// Rising line with an area fill underneath.
let pts: [CGFloat] = [0.22, 0.30, 0.27, 0.42, 0.50, 0.46, 0.63, 0.78]
let x0 = rect.minX + 120, x1 = rect.maxX - 120, yBase = rect.minY + 130, yTop = rect.maxY - 150
func pt(_ i: Int) -> NSPoint {
    NSPoint(x: x0 + (x1 - x0) * CGFloat(i) / CGFloat(pts.count - 1), y: yBase + (yTop - yBase) * pts[i])
}
let area = NSBezierPath()
area.move(to: NSPoint(x: x0, y: yBase))
for i in pts.indices { area.line(to: pt(i)) }
area.line(to: NSPoint(x: x1, y: yBase)); area.close()
NSColor.white.withAlphaComponent(0.18).setFill(); area.fill()

let line = NSBezierPath()
line.lineWidth = 34; line.lineCapStyle = .round; line.lineJoinStyle = .round
line.move(to: pt(0))
for i in pts.indices.dropFirst() { line.line(to: pt(i)) }
NSColor.white.setStroke(); line.stroke()

let end = pt(pts.count - 1)
NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(x: end.x - 40, y: end.y - 40, width: 80, height: 80)).fill()

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
