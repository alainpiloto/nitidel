import AppKit

enum CaptureMode {
    case edit, ocr, pin, color, scroll

    var title: String {
        switch self {
        case .edit: return "Captura"
        case .ocr: return "Copiar texto (OCR)"
        case .pin: return "Fijar en pantalla"
        case .color: return "Selector de color"
        case .scroll: return "Captura con desplazamiento"
        }
    }

    var hint: String {
        switch self {
        case .color: return "Clic para copiar el color · Esc cancelar"
        case .scroll: return "Arrastra solo sobre el contenido que se desplaza (sin barras laterales ni de herramientas) · Esc cancelar"
        default: return "Arrastra para seleccionar · Clic en una ventana · ⏎ pantalla completa · C copia color · Esc cancelar"
        }
    }
}

enum OverlayResult {
    case cancel
    case color(String)
    /// rect: en puntos, relativo a la pantalla (origen abajo-izquierda). dragged: false si fue clic en ventana o ⏎.
    case area(image: CGImage, scale: CGFloat, screen: NSScreen, rect: CGRect, windowID: CGWindowID?, dragged: Bool)
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Pantalla congelada a pantalla completa en cada monitor, con selección de área o ventana.
@MainActor
final class OverlayController {
    static private(set) var current: OverlayController?

    private var windows: [NSWindow] = []
    private let completion: (OverlayResult) -> Void
    let mode: CaptureMode
    let windowsInfo: [WindowInfo]

    init(shots: [ScreenShot], windows: [WindowInfo], mode: CaptureMode, completion: @escaping (OverlayResult) -> Void) {
        self.mode = mode
        self.windowsInfo = windows
        self.completion = completion
        for shot in shots {
            let w = OverlayWindow(contentRect: shot.screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = true
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.setFrame(shot.screen.frame, display: false)
            let container = NSView(frame: CGRect(origin: .zero, size: shot.screen.frame.size))
            container.wantsLayer = true
            container.layer?.contents = shot.image
            container.layer?.contentsGravity = .resize
            let hud = OverlayView(frame: container.bounds, shot: shot, controller: self)
            hud.autoresizingMask = [.width, .height]
            container.addSubview(hud)
            w.contentView = container
            self.windows.append(w)
        }
    }

    func show() {
        OverlayController.current = self
        NSApp.activate(ignoringOtherApps: true)
        let mouseScreen = screenUnderMouse()
        for w in windows {
            w.orderFrontRegardless()
            if w.frame == mouseScreen.frame { w.makeKeyAndOrderFront(nil) }
        }
        for w in windows { (w.contentView?.subviews.first as? OverlayView)?.syncMouse() }
        NSCursor.crosshair.set()
    }

    func finish(_ result: OverlayResult) {
        guard OverlayController.current === self else { return }
        OverlayController.current = nil
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        NSCursor.arrow.set()
        completion(result)
    }

    func refreshAll() {
        for w in windows { (w.contentView?.subviews.first as? OverlayView)?.syncMouse() }
    }
}

@MainActor
private final class OverlayView: NSView {
    let shot: ScreenShot
    unowned let controller: OverlayController
    private var mouse: CGPoint?
    private var dragStart: CGPoint?
    private var selection: CGRect?
    private var hover: (rect: CGRect, id: CGWindowID)?

    init(frame: CGRect, shot: ScreenShot, controller: OverlayController) {
        self.shot = shot
        self.controller = controller
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    private var sx: CGFloat { CGFloat(shot.image.width) / bounds.width }
    private var sy: CGFloat { CGFloat(shot.image.height) / bounds.height }

    private func pixelRect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * sx, y: (bounds.height - r.maxY) * sy, width: r.width * sx, height: r.height * sy).integral
    }

    private func pixel(at p: CGPoint) -> (Int, Int) {
        (Int(p.x * sx), Int((bounds.height - p.y) * sy))
    }

    func syncMouse() {
        let global = NSEvent.mouseLocation
        update {
            if NSMouseInRect(global, shot.screen.frame, false) {
                mouse = CGPoint(x: global.x - shot.screen.frame.minX, y: global.y - shot.screen.frame.minY)
                updateHover(global)
            } else {
                mouse = nil
                hover = nil
            }
        }
    }

    /// Redibuja solo lo que cambia: en una pantalla 4K redibujarla entera en cada movimiento del ratón va a tirones,
    /// y las pantallas sin ratón no se tocan.
    private func update(_ change: () -> Void) {
        let before = dirtyAreas()
        change()
        for r in before + dirtyAreas() { setNeedsDisplay(r) }
    }

    /// Zonas que dibuja el estado actual (con margen para etiquetas, que se recolocan junto a los bordes).
    private func dirtyAreas() -> [CGRect] {
        var out: [CGRect] = []
        if let m = mouse {
            out.append(CGRect(x: 0, y: m.y - 3, width: bounds.width, height: 6))       // guías
            out.append(CGRect(x: m.x - 3, y: 0, width: 6, height: bounds.height))
            out.append(loupeBox(at: m).insetBy(dx: -110, dy: -50))                     // lupa y su etiqueta
            out.append(CGRect(x: 0, y: bounds.height - 90, width: bounds.width, height: 90)) // indicación superior
        }
        if let h = hover?.rect { out.append(h.insetBy(dx: -4, dy: -4)) }
        if let sel = selection {
            out.append(sel.insetBy(dx: -4, dy: -4))
            out.append(CGRect(x: 0, y: sel.minY - 40, width: bounds.width, height: 44)) // medidas (se recolocan en los bordes)
        }
        return out
    }

    private func updateHover(_ global: CGPoint) {
        guard controller.mode != .color, controller.mode != .scroll, let w = controller.windowsInfo.first(where: { $0.frame.contains(global) }) else {
            hover = nil
            return
        }
        let r = w.frame.offsetBy(dx: -shot.screen.frame.minX, dy: -shot.screen.frame.minY).intersection(bounds)
        hover = r.isNull ? nil : (r, w.id)
    }

    override func mouseEntered(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        controller.refreshAll()
    }

    override func mouseMoved(with event: NSEvent) {
        if window?.isKeyWindow == false { window?.makeKey(); window?.makeFirstResponder(self) }
        controller.refreshAll()
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if controller.mode == .color { copyColor(at: p); return }
        update {
            dragStart = p
            selection = nil
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let s = dragStart else { return }
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(p.x, 0), bounds.width)
        p.y = min(max(p.y, 0), bounds.height)
        if event.modifierFlags.contains(.shift) { p = Renderer.constrain(s, p, tool: .rect) }
        update {
            selection = CGRect.from(s, p)
            mouse = p
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        if let sel = selection, sel.width >= 4, sel.height >= 4 {
            finishArea(sel, windowID: nil, dragged: true)
        } else if let h = hover {
            finishArea(h.rect, windowID: h.id, dragged: false)
        } else {
            update { selection = nil }
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: controller.finish(.cancel)                                         // Esc
        case 36, 76: finishArea(bounds, windowID: nil, dragged: false)              // ⏎
        default:
            if event.charactersIgnoringModifiers?.lowercased() == "c", controller.mode != .scroll, let m = mouse { copyColor(at: m) }
        }
    }

    private func copyColor(at p: CGPoint) {
        let (x, y) = pixel(at: p)
        guard let c = pixelColor(shot.image, x: x, y: y) else { return }
        controller.finish(.color(c.hexString))
    }

    private func finishArea(_ r: CGRect, windowID: CGWindowID?, dragged: Bool) {
        guard controller.mode != .color, let img = shot.image.cropping(to: pixelRect(r)) else { return }
        controller.finish(.area(image: img, scale: shot.scale, screen: shot.screen, rect: r, windowID: windowID, dragged: dragged))
    }

    // MARK: - Dibujo

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let hole: CGRect? = selection ?? (dragStart == nil ? hover?.rect : nil)

        ctx.saveGState()
        ctx.addRect(bounds)
        if let h = hole { ctx.addRect(h) }
        ctx.setFillColor(NSColor.black.withAlphaComponent(controller.mode == .color ? 0.0 : 0.32).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        if let s = selection {
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(s)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(s)
            let label = "\(Int(s.width * sx)) × \(Int(s.height * sy))"
            drawBadge(label, at: CGPoint(x: s.maxX - 4, y: s.minY - 6), alignRight: true, below: true)
        } else if let h = hover?.rect, dragStart == nil {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(h.insetBy(dx: 1.5, dy: 1.5))
        }

        if let m = mouse {
            if selection == nil {
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [4, 4])
                ctx.strokeLineSegments(between: [CGPoint(x: 0, y: m.y), CGPoint(x: bounds.width, y: m.y),
                                                 CGPoint(x: m.x, y: 0), CGPoint(x: m.x, y: bounds.height)])
                ctx.setLineDash(phase: 0, lengths: [])
            }
            drawLoupe(at: m, ctx)
        }

        if mouse != nil {
            drawBadge("\(controller.mode.title) — \(controller.mode.hint)",
                      at: CGPoint(x: bounds.midX, y: bounds.height - 40), center: true)
        }
    }

    private static let loupePixels = 15, loupeZoom: CGFloat = 8

    private func loupeBox(at m: CGPoint) -> CGRect {
        let size = CGFloat(Self.loupePixels) * Self.loupeZoom
        var origin = CGPoint(x: m.x + 24, y: m.y - size - 24)
        if origin.x + size > bounds.width { origin.x = m.x - size - 24 }
        if origin.y < 40 { origin.y = m.y + 24 }
        return CGRect(origin: origin, size: CGSize(width: size, height: size))
    }

    private func drawLoupe(at m: CGPoint, _ ctx: CGContext) {
        let n = Self.loupePixels, zoom = Self.loupeZoom
        let (px, py) = pixel(at: m)
        let src = CGRect(x: px - n / 2, y: py - n / 2, width: n, height: n)
        let box = loupeBox(at: m)

        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)
        let full = CGRect(origin: .zero, size: shot.image.pixelSize)
        let clipped = src.intersection(full)
        if !clipped.isNull, let crop = shot.image.cropping(to: clipped) {
            ctx.interpolationQuality = .none
            let dst = CGRect(x: box.minX + (clipped.minX - src.minX) * zoom,
                             y: box.maxY - (clipped.maxY - src.minY) * zoom,
                             width: clipped.width * zoom, height: clipped.height * zoom)
            ctx.draw(crop, in: dst)
        }
        let center = CGRect(x: box.minX + CGFloat(n / 2) * zoom, y: box.minY + CGFloat(n / 2) * zoom, width: zoom, height: zoom)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(center)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(2)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.strokePath()

        let hex = pixelColor(shot.image, x: px, y: py)?.hexString ?? "—"
        drawBadge("\(hex)   \(px), \(py)", at: CGPoint(x: box.midX, y: box.minY - 6), center: true, below: true)
    }

    private static let badgeAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.safeMonospaced(ofSize: 11.5, weight: .medium),
        .foregroundColor: NSColor.white,
    ]

    private func drawBadge(_ text: String, at p: CGPoint, alignRight: Bool = false, center: Bool = false, below: Bool = false) {
        let s = NSAttributedString(string: text, attributes: Self.badgeAttrs)
        let size = s.size()
        var r = CGRect(x: p.x, y: p.y, width: size.width + 14, height: size.height + 8)
        if alignRight { r.origin.x -= r.width }
        if center { r.origin.x -= r.width / 2 }
        if below { r.origin.y -= r.height }
        r.origin.x = min(max(r.origin.x, 4), bounds.width - r.width - 4)
        r.origin.y = min(max(r.origin.y, 4), bounds.height - r.height - 4)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        s.draw(at: CGPoint(x: r.minX + 7, y: r.minY + 4))
    }
}
