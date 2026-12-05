import AppKit
import CoreImage

/// Dibuja el documento en un CGContext con eje Y hacia abajo y unidades en píxeles del documento.
/// Se usa tanto para la vista del editor como para exportar, así lo que ves es lo que se copia.
enum Renderer {
    struct Layout { var size: CGSize; var content: CGRect }

    static func padding(for crop: CGRect) -> CGFloat {
        (min(crop.width, crop.height) * 0.07).rounded()
    }

    static func layout(crop: CGRect, backdrop: Bool) -> Layout {
        guard backdrop else { return Layout(size: crop.size, content: CGRect(origin: .zero, size: crop.size)) }
        let p = padding(for: crop)
        return Layout(size: CGSize(width: crop.width + p * 2, height: crop.height + p * 2),
                      content: CGRect(x: p, y: p, width: crop.width, height: crop.height))
    }

    /// Dibuja una CGImage derecha en un contexto con Y hacia abajo.
    static func drawImage(_ img: CGImage, in r: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    /// - shadowScale: factor de píxeles del documento a píxeles del dispositivo (las sombras de CG no siguen la CTM).
    /// - base: copia reducida de `doc.base` para pintar en pantalla; se estira a su tamaño real.
    static func render(_ doc: EditorDocument, in ctx: CGContext, crop: CGRect, backdrop: Bool,
                       shadowScale: CGFloat, skip: Int? = nil, base: CGImage? = nil) {
        let L = layout(crop: crop, backdrop: backdrop)
        ctx.saveGState()
        if backdrop {
            let colors = Backdrop.presets[min(doc.backdrop.preset, Backdrop.presets.count - 1)].colors
            if let cs = CGColorSpace(name: CGColorSpace.sRGB),
               let g = CGGradient(colorsSpace: cs, colors: colors.map(\.cgColor) as CFArray, locations: [0, 1]) {
                ctx.saveGState()
                ctx.clip(to: CGRect(origin: .zero, size: L.size))
                ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: L.size.width, y: L.size.height), options: [])
                ctx.restoreGState()
            }
            let p = padding(for: crop)
            ctx.setShadow(offset: CGSize(width: 0, height: -p * 0.18 * shadowScale), blur: p * 0.45 * shadowScale,
                          color: NSColor.black.withAlphaComponent(0.38).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let radius = 10 * doc.scale
            ctx.addPath(CGPath(roundedRect: L.content, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
        } else {
            ctx.clip(to: L.content)
        }
        ctx.translateBy(x: L.content.minX - crop.minX, y: L.content.minY - crop.minY)
        drawImage(base ?? doc.base, in: doc.fullRect, ctx)
        drawAnnotations(doc.annotations, doc: doc, in: ctx, shadowScale: shadowScale, skip: skip)
        if backdrop { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    static func export(_ doc: EditorDocument) -> CGImage? {
        let L = layout(crop: doc.crop, backdrop: doc.backdrop.enabled)
        let w = Int(L.size.width.rounded()), h = Int(L.size.height.rounded())
        guard w > 0, h > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        render(doc, in: ctx, crop: doc.crop, backdrop: doc.backdrop.enabled, shadowScale: 1)
        return ctx.makeImage()
    }

    // MARK: - Anotaciones

    static func drawAnnotations(_ list: [Annotation], doc: EditorDocument, in ctx: CGContext,
                                shadowScale: CGFloat, skip: Int? = nil) {
        var counter = 0
        var spots: [CGRect] = []
        for (i, a) in list.enumerated() {
            if a.tool == .counter { counter += 1 }
            if i == skip { continue }
            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            let softShadow = { ctx.setShadow(offset: .zero, blur: max(a.width, 2) * 1.5 * shadowScale,
                                             color: NSColor.black.withAlphaComponent(0.28).cgColor) }
            switch a.tool {
            case .arrow:
                softShadow()
                ctx.setFillColor(a.color.cgColor)
                ctx.addPath(arrowPath(from: a.start, to: a.end, width: a.width * 1.35))
                ctx.fillPath()
            case .rect:
                softShadow()
                ctx.setStrokeColor(a.color.cgColor)
                ctx.setLineWidth(a.width)
                ctx.addPath(CGPath(roundedRect: a.rect, cornerWidth: a.width, cornerHeight: a.width, transform: nil))
                ctx.strokePath()
            case .oval:
                softShadow()
                ctx.setStrokeColor(a.color.cgColor)
                ctx.setLineWidth(a.width)
                ctx.strokeEllipse(in: a.rect)
            case .line:
                softShadow()
                ctx.setStrokeColor(a.color.cgColor)
                ctx.setLineWidth(a.width)
                ctx.strokeLineSegments(between: [a.start, a.end])
            case .freehand:
                softShadow()
                ctx.setStrokeColor(a.color.cgColor)
                ctx.setLineWidth(a.width)
                ctx.addLines(between: a.points)
                ctx.strokePath()
            case .highlighter:
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(a.color.withAlphaComponent(0.45).cgColor)
                ctx.fill(a.rect)
            case .blur where a.opaque:
                // ⌘R tapa con un bloque opaco: el texto pixelado o desenfocado a veces se reconstruye (Depix y similares).
                ctx.setFillColor(NSColor(hex: "#1C1C1E").cgColor)
                ctx.addPath(CGPath(roundedRect: a.rect, cornerWidth: a.rect.height * 0.18, cornerHeight: a.rect.height * 0.18, transform: nil))
                ctx.fillPath()
            case .blur:
                let r = a.rect.intersection(doc.fullRect).integral
                if let img = heavyBlur(doc, r) { drawImage(img, in: r, ctx) }
            case .text:
                drawText(a, ctx)
            case .counter:
                softShadow()
                drawCounter(a, number: counter, ctx)
            case .spotlight:
                spots.append(a.rect)
            case .select, .crop:
                break
            }
            ctx.restoreGState()
        }
        if !spots.isEmpty {
            ctx.saveGState()
            ctx.addRect(doc.fullRect)
            for r in spots { ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6 * doc.scale, cornerHeight: 6 * doc.scale, transform: nil)) }
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Pixela y luego desenfoca la zona de la imagen base, con un radio proporcional a su tamaño
    /// para que el texto no se lea aunque la zona sea grande.
    static func heavyBlur(_ doc: EditorDocument, _ r: CGRect) -> CGImage? {
        guard r.width >= 1, r.height >= 1 else { return nil }
        let key = "\(r)"
        if let c = doc.blurCache[key] { return c }
        guard let crop = doc.base.cropping(to: r) else { return nil }
        let radius = max(10 * doc.scale, min(r.width, r.height) * 0.5)
        let src = CIImage(cgImage: crop)
        let out = src.clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: radius, kCIInputCenterKey: CIVector(x: 0, y: 0)])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: src.extent)
        guard let img = ciContext.createCGImage(out, from: src.extent) else { return nil }
        if doc.blurCache.count > 64 { doc.blurCache.removeAll() }
        doc.blurCache[key] = img
        return img
    }

    static func arrowPath(from a: CGPoint, to b: CGPoint, width w: CGFloat) -> CGPath {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(hypot(dx, dy), 0.001)
        let ux = dx / len, uy = dy / len, nx = -uy, ny = ux
        let headLen = min(len * 0.6, w * 4.2), headW = w * 3.4
        let base = CGPoint(x: b.x - ux * headLen, y: b.y - uy * headLen)
        func off(_ o: CGPoint, _ s: CGFloat) -> CGPoint { CGPoint(x: o.x + nx * s, y: o.y + ny * s) }
        let path = CGMutablePath()
        path.move(to: off(a, w * 0.2))
        path.addLine(to: off(base, w * 0.55))
        path.addLine(to: off(base, headW / 2))
        path.addLine(to: b)
        path.addLine(to: off(base, -headW / 2))
        path.addLine(to: off(base, -w * 0.55))
        path.addLine(to: off(a, -w * 0.2))
        path.closeSubpath()
        return path
    }

    static func textAttributes(_ a: Annotation) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: a.fontSize, weight: .bold),
         .foregroundColor: a.color,
         .strokeColor: a.color.contrasting,
         .strokeWidth: -2.5]
    }

    static func textSize(_ a: Annotation) -> CGSize {
        let s = NSAttributedString(string: a.text.isEmpty ? " " : a.text, attributes: textAttributes(a)).size()
        return CGSize(width: ceil(s.width), height: ceil(s.height))
    }

    static func drawText(_ a: Annotation, _ ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSAttributedString(string: a.text, attributes: textAttributes(a)).draw(at: a.start)
        NSGraphicsContext.restoreGraphicsState()
    }

    static func counterRadius(_ a: Annotation) -> CGFloat { a.fontSize * 0.72 }

    static func drawCounter(_ a: Annotation, number: Int, _ ctx: CGContext) {
        let r = counterRadius(a)
        let circle = CGRect(x: a.start.x - r, y: a.start.y - r, width: r * 2, height: r * 2)
        ctx.setFillColor(a.color.cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(max(1.5, r * 0.12))
        ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.06, dy: r * 0.06))
        let textColor: NSColor = a.color.contrasting.alphaComponent > 0.8 ? .white : .black
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: r * 1.1, weight: .heavy),
                                                    .foregroundColor: textColor]
        let s = NSAttributedString(string: "\(number)", attributes: attrs)
        let size = s.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        s.draw(at: CGPoint(x: a.start.x - size.width / 2, y: a.start.y - size.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Restringe a 45° (líneas) o a proporción cuadrada (cajas) con Mayús.
    static func constrain(_ a: CGPoint, _ b: CGPoint, tool: Tool) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        if tool.isBoxed {
            let m = max(abs(dx), abs(dy))
            return CGPoint(x: a.x + (dx < 0 ? -m : m), y: a.y + (dy < 0 ? -m : m))
        }
        let step = CGFloat.pi / 4
        let ang = (atan2(dy, dx) / step).rounded() * step
        let len = hypot(dx, dy)
        return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
    }
}
