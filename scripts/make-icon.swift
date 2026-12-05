// Genera el icono de la app (1024×1024 PNG). Uso: swift scripts/make-icon.swift salida.png
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(srgbRed: 0.36, green: 0.42, blue: 1, alpha: 1),
                        NSColor(srgbRed: 0.69, green: 0.49, blue: 0.97, alpha: 1)])!.draw(in: shape, angle: -45)
    NSColor.white.setStroke()
    let c: CGFloat = 150, inset: CGFloat = 250, lw: CGFloat = 46
    for (x, y, dx, dy) in [(inset, inset, 1.0, 1.0), (size - inset, inset, -1.0, 1.0),
                           (inset, size - inset, 1.0, -1.0), (size - inset, size - inset, -1.0, -1.0)] {
        let p = NSBezierPath()
        p.lineWidth = lw
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.move(to: NSPoint(x: x, y: y + dy * c))
        p.line(to: NSPoint(x: x, y: y))
        p.line(to: NSPoint(x: x + dx * c, y: y))
        p.stroke()
    }
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 400, y: 400)); arrow.line(to: NSPoint(x: 600, y: 600))
    arrow.lineWidth = 44; arrow.lineCapStyle = .round
    NSColor(srgbRed: 1, green: 0.85, blue: 0.3, alpha: 1).setStroke(); arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 640, y: 640)); head.line(to: NSPoint(x: 520, y: 620)); head.line(to: NSPoint(x: 620, y: 520)); head.close()
    NSColor(srgbRed: 1, green: 0.85, blue: 0.3, alpha: 1).setFill(); head.fill()
    return true
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
