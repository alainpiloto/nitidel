import AppKit

/// Lienzo del editor: muestra el documento ajustado a la ventana y traduce el ratón a coordenadas de imagen.
@MainActor
final class CanvasView: NSView, NSTextFieldDelegate {
    let doc: EditorDocument
    weak var controller: EditorController?

    var tool: Tool = .arrow {
        didSet {
            if oldValue == .crop && tool != .crop { commitCrop() }
            if tool == .crop { pendingCrop = doc.crop }
            commitText()
            selected = nil
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }
    var color: NSColor = Palette.colors[0] {
        didSet { applyToSelection { $0.color = self.color } }
    }
    var sizeLevel = 1 {
        didSet { applyToSelection { a in a.width = self.strokeWidth; if a.fontSize > 0 { a.fontSize = self.fontSize } } }
    }
    /// Anotaciones seleccionadas. Las acciones de una sola (tiradores, capas, voltear) usan `selected`.
    var selection = IndexSet() { didSet { needsDisplay = true } }
    var selected: Int? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { IndexSet(integer: $0) } ?? [] }
    }
    /// Portapapeles de anotaciones, compartido entre editores. Se desplaza tras cada pegado para que
    /// las copias no queden apiladas.
    private static var clipboard: [Annotation] = []
    private var marquee: (anchor: CGPoint, base: IndexSet, rect: CGRect)?

    private var drawing: Annotation?
    private var moveAnchor: CGPoint?
    private var resizing: (index: Int, handle: Handle, original: Annotation)?
    private var duplicateOnDrag = false
    private var clickedIndex: Int?
    private var movedSinceDown = false
    private var cropAnchor: CGPoint?
    private var pendingCrop: CGRect = .zero
    /// Con el botón pulsado, el teclado no debe tocar el documento: los índices guardados al pulsar
    /// (tirador, recuadro, elemento pulsado) apuntarían a otra anotación o fuera de la lista.
    var dragging: Bool { resizing != nil || marquee != nil || moveAnchor != nil || drawing != nil || cropAnchor != nil }
    private var textField: NSTextField?
    private var textAnchor: CGPoint = .zero
    private var editingIndex: Int?
    private var preview: (factor: CGFloat, image: CGImage)?

    var strokeWidth: CGFloat { Palette.strokePoints[sizeLevel] * doc.scale }
    var fontSize: CGFloat { Palette.fontPoints[sizeLevel] * doc.scale }

    init(doc: EditorDocument) {
        self.doc = doc
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Geometría

    private var showsCropView: Bool { tool == .crop }
    private var viewCrop: CGRect { showsCropView ? doc.fullRect : doc.crop }
    private var viewBackdrop: Bool { !showsCropView && doc.backdrop.enabled }

    /// Márgenes del lienzo; el inferior deja sitio a la barra de herramientas flotante.
    static let insets = NSEdgeInsets(top: 24, left: 24, bottom: 84, right: 24)

    private struct Transform { var scale: CGFloat; var origin: CGPoint; var layout: Renderer.Layout; var crop: CGRect }

    private var transform: Transform {
        let crop = viewCrop
        let L = Renderer.layout(crop: crop, backdrop: viewBackdrop)
        let i = Self.insets
        let avail = CGRect(x: i.left, y: i.top, width: bounds.width - i.left - i.right, height: bounds.height - i.top - i.bottom)
        let s = max(0.01, min(avail.width / L.size.width, avail.height / L.size.height, 1 / doc.scale))
        let origin = CGPoint(x: (bounds.midX - L.size.width * s / 2).rounded(), y: (bounds.midY - L.size.height * s / 2).rounded())
        return Transform(scale: s, origin: origin, layout: L, crop: crop)
    }

    func toImage(_ p: CGPoint) -> CGPoint {
        let t = transform
        return CGPoint(x: (p.x - t.origin.x) / t.scale - t.layout.content.minX + t.crop.minX,
                       y: (p.y - t.origin.y) / t.scale - t.layout.content.minY + t.crop.minY)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        let t = transform
        return CGPoint(x: (p.x - t.crop.minX + t.layout.content.minX) * t.scale + t.origin.x,
                       y: (p.y - t.crop.minY + t.layout.content.minY) * t.scale + t.origin.y)
    }

    private func clampToImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), CGFloat(doc.base.width)), y: min(max(p.y, 0), CGFloat(doc.base.height)))
    }

    // MARK: - Dibujo

    override func draw(_ dirtyRect: NSRect) {
        Theme.canvas.setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let t = transform
        let backing = window?.backingScaleFactor ?? 2

        ctx.saveGState()
        ctx.translateBy(x: t.origin.x, y: t.origin.y)
        ctx.scaleBy(x: t.scale, y: t.scale)
        ctx.interpolationQuality = t.scale < 1 / doc.scale ? .high : .none

        if !viewBackdrop {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -4 * backing), blur: 18 * backing,
                          color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
            ctx.fill(t.layout.content)
            ctx.restoreGState()
        }
        Renderer.render(doc, in: ctx, crop: t.crop, backdrop: viewBackdrop, shadowScale: t.scale * backing, skip: editingIndex,
                        base: previewBase(devicePerPixel: t.scale * backing))

        ctx.translateBy(x: t.layout.content.minX - t.crop.minX, y: t.layout.content.minY - t.crop.minY)
        if let d = drawing {
            Renderer.drawAnnotations([d], doc: doc, in: ctx, shadowScale: t.scale * backing)
        }
        let px = 1 / t.scale
        if showsCropView {
            ctx.saveGState()
            ctx.addRect(doc.fullRect)
            ctx.addRect(pendingCrop)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5 * px)
            ctx.stroke(pendingCrop)
            for c in [CGPoint(x: pendingCrop.minX, y: pendingCrop.minY), CGPoint(x: pendingCrop.maxX, y: pendingCrop.minY),
                      CGPoint(x: pendingCrop.minX, y: pendingCrop.maxY), CGPoint(x: pendingCrop.maxX, y: pendingCrop.maxY)] {
                ctx.fill(CGRect(x: c.x - 4 * px, y: c.y - 4 * px, width: 8 * px, height: 8 * px))
            }
            ctx.restoreGState()
        }
        if let m = marquee {
            ctx.setFillColor(Theme.accent.withAlphaComponent(0.12).cgColor)
            ctx.fill(m.rect)
            ctx.setStrokeColor(Theme.accent.cgColor)
            ctx.setLineWidth(1 * px)
            ctx.stroke(m.rect)
        }
        if selection.count > 1 {
            ctx.saveGState()
            ctx.setStrokeColor(Theme.accent.cgColor)
            ctx.setLineWidth(1.5 * px)
            ctx.setLineDash(phase: 0, lengths: [5 * px, 4 * px])
            for i in selection where i < doc.annotations.count { ctx.stroke(doc.annotations[i].frame) }
            ctx.restoreGState()
        }
        if let i = selected, i < doc.annotations.count {
            let a = doc.annotations[i]
            ctx.saveGState()
            ctx.setStrokeColor(Theme.accent.cgColor)
            ctx.setLineWidth(1.5 * px)
            if !a.usesEndpoints {
                ctx.setLineDash(phase: 0, lengths: [5 * px, 4 * px])
                ctx.stroke(a.frame)
                ctx.setLineDash(phase: 0, lengths: [])
            }
            for (h, c) in a.handles {
                let r = CGRect(x: c.x - 4.5 * px, y: c.y - 4.5 * px, width: 9 * px, height: 9 * px)
                ctx.setFillColor(NSColor.white.cgColor)
                if case .endpoint = h { ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r) } else { ctx.fill(r); ctx.stroke(r) }
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()

        if showsCropView {
            let r = pendingCrop
            let label = "\(Int(r.width)) × \(Int(r.height))  ·  ⏎ aplicar · doble clic restaura"
            let s = NSAttributedString(string: label, attributes: Self.cropBadgeAttrs)
            let size = s.size()
            let p = toView(CGPoint(x: r.minX, y: r.maxY))
            let box = CGRect(x: max(4, p.x), y: min(bounds.height - size.height - Self.insets.bottom, p.y + 6), width: size.width + 12, height: size.height + 6)
            NSColor.black.withAlphaComponent(0.7).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            s.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3))
        }
    }

    private static let cropBadgeAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.safeMonospaced(ofSize: 11, weight: .medium),
        .foregroundColor: NSColor.white,
    ]

    /// Copia reducida de la imagen para pintar en pantalla: reescalar la original en cada arrastre es muy lento
    /// en capturas largas (3000×40000 px). Va en escalones de potencia de 2 para no regenerarla al redimensionar.
    private func previewBase(devicePerPixel f: CGFloat) -> CGImage? {
        guard f < 0.5 else { return nil }
        let factor = pow(2, ceil(log2(f)))
        if let p = preview, p.factor == factor { return p.image }
        let w = max(1, Int(CGFloat(doc.base.width) * factor)), h = max(1, Int(CGFloat(doc.base.height) * factor))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(doc.base, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let img = ctx.makeImage() else { return nil }
        preview = (factor, img)
        return img
    }

    override func resetCursorRects() {
        let c: NSCursor
        switch tool {
        case .select: c = .arrow
        case .text: c = .iBeam
        default: c = .crosshair
        }
        addCursorRect(bounds, cursor: c)
    }

    // MARK: - Ratón

    private func hit(_ p: CGPoint) -> Int? {
        doc.annotations.indices.reversed().first { doc.annotations[$0].bounds().contains(p) }
    }

    /// Tirador de la selección bajo un punto de la vista (tolerancia de 7 pt).
    private func handleHit(_ viewPoint: CGPoint) -> Handle? {
        guard let i = selected, i < doc.annotations.count else { return nil }
        return doc.annotations[i].handles.first { hypot(toView($0.1).x - viewPoint.x, toView($0.1).y - viewPoint.y) <= 7 }?.0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard tool == .select, textField == nil else { return }
        let v = convert(event.locationInWindow, from: nil)
        if let h = handleHit(v) {
            switch h {
            case .box(1), .box(5): NSCursor.resizeUpDown.set()
            case .box(3), .box(7): NSCursor.resizeLeftRight.set()
            default: NSCursor.crosshair.set()
            }
        } else if hit(toImage(v)) != nil {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if textField != nil { commitText(); window?.makeFirstResponder(self); return }
        window?.makeFirstResponder(self)
        if event.modifierFlags.contains(.command) { controller?.beginDrag(with: event, from: self); return }
        let p = toImage(convert(event.locationInWindow, from: nil))
        movedSinceDown = false

        duplicateOnDrag = false
        switch tool {
        case .select:
            if let i = selected, let h = handleHit(convert(event.locationInWindow, from: nil)) {
                resizing = (i, h, doc.annotations[i])
                return
            }
            let shift = event.modifierFlags.contains(.shift)
            guard let i = hit(p) else {
                // Arrastrar sobre el fondo selecciona con un recuadro (con Mayús, se suma a lo que había).
                if !shift { selection = [] }
                marquee = (p, selection, .zero)
                return
            }
            if shift {
                if selection.contains(i) { selection.remove(i); return }
                selection.insert(i)
            } else if !selection.contains(i) {
                selection = [i]
            }
            if event.clickCount == 2, !shift, doc.annotations[i].tool == .text {
                beginText(at: doc.annotations[i].start, editing: i)
                return
            }
            moveAnchor = p
            clickedIndex = shift ? nil : i
            duplicateOnDrag = event.modifierFlags.contains(.option)
        case .crop:
            if event.clickCount == 2 {
                pendingCrop = doc.fullRect
                cropAnchor = nil
            } else {
                cropAnchor = clampToImage(p)
            }
        case .text:
            if let i = hit(p), doc.annotations[i].tool == .text {
                beginText(at: doc.annotations[i].start, editing: i)
            } else {
                beginText(at: p, editing: nil)
            }
        case .counter:
            doc.checkpoint()
            doc.annotations.append(Annotation(tool: .counter, points: [p], color: color, width: strokeWidth, fontSize: fontSize))
            controller?.documentChanged()
        default:
            drawing = Annotation(tool: tool, points: [p, p], color: color, width: strokeWidth)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        var p = toImage(convert(event.locationInWindow, from: nil))
        let shift = event.modifierFlags.contains(.shift)
        switch tool {
        case .select:
            if let r = resizing {
                if !movedSinceDown { doc.checkpoint(); movedSinceDown = true }
                doc.annotations[r.index] = r.original.resized(r.handle, to: p, constrain: shift)
                break
            }
            if let m = marquee {
                let r = CGRect.from(m.anchor, p)
                marquee?.rect = r
                selection = m.base.union(IndexSet(doc.annotations.indices.filter { doc.annotations[$0].bounds().intersects(r) }))
                break
            }
            guard let a = moveAnchor, !selection.isEmpty else { return }
            if !movedSinceDown {
                doc.checkpoint()
                movedSinceDown = true
                if duplicateOnDrag { insertCopies(selection.map { doc.annotations[$0] }) }   // ⌥: el original se queda
            }
            for i in selection { doc.annotations[i].move(by: CGVector(dx: p.x - a.x, dy: p.y - a.y)) }
            moveAnchor = p
        case .crop:
            guard let a = cropAnchor else { return }
            p = clampToImage(p)
            if shift { p = clampToImage(Renderer.constrain(a, p, tool: .crop)) }
            pendingCrop = CGRect.from(a, p)
        default:
            guard var d = drawing else { return }
            if d.tool == .freehand {
                d.points.append(p)
            } else {
                d.points[d.points.count - 1] = shift ? Renderer.constrain(d.start, p, tool: d.tool) : p
            }
            drawing = d
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let d = drawing {
            drawing = nil
            if d.isSignificant {
                doc.checkpoint()
                doc.annotations.append(d)
                controller?.documentChanged()
            }
        }
        if tool == .crop, pendingCrop.width < 8 || pendingCrop.height < 8 { pendingCrop = doc.crop }
        if movedSinceDown { controller?.documentChanged() }
        // Clic sin arrastrar sobre un elemento de un grupo: se queda solo ese.
        else if let i = clickedIndex, selection.count > 1 { selection = [i] }
        clickedIndex = nil
        moveAnchor = nil
        marquee = nil
        resizing = nil
        cropAnchor = nil
        needsDisplay = true
    }

    // MARK: - Menú contextual

    private static let colorNames = ["Rojo", "Naranja", "Amarillo", "Verde", "Azul", "Morado", "Negro", "Blanco"]

    override func menu(for event: NSEvent) -> NSMenu? {
        guard textField == nil else { return nil }
        let p = toImage(convert(event.locationInWindow, from: nil))
        let m = NSMenu()
        func item(_ title: String, _ key: String, _ mods: NSEvent.ModifierFlags, _ action: Selector, tag: Int = 0) {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
            it.keyEquivalentModifierMask = mods
            it.target = self
            it.tag = tag
            m.addItem(it)
        }
        guard let i = hit(p) else {
            guard !Self.clipboard.isEmpty else { return nil }
            item("Pegar", "v", .command, #selector(paste))
            return m
        }
        if tool != .select { controller?.select(tool: .select) }
        if !selection.contains(i) { selected = i }
        let a = doc.annotations[i]
        let single = selection.count == 1
        if single && a.tool == .text { item("Editar texto", "", [], #selector(menuEditText)); m.addItem(.separator()) }
        item("Cortar", "x", .command, #selector(cutSelection))
        item("Copiar", "c", .command, #selector(menuCopy))
        if !Self.clipboard.isEmpty { item("Pegar", "v", .command, #selector(paste)) }
        item("Duplicar", "d", .command, #selector(duplicateSelection))
        item("Eliminar", "\u{8}", [], #selector(deleteSelection))
        if single {
            m.addItem(.separator())
            item("Traer al frente", "]", [.command, .option], #selector(menuOrder(_:)), tag: 2)
            item("Traer adelante", "]", .command, #selector(menuOrder(_:)), tag: 1)
            item("Enviar atrás", "[", .command, #selector(menuOrder(_:)), tag: -1)
            item("Enviar al fondo", "[", [.command, .option], #selector(menuOrder(_:)), tag: -2)
        }
        if single && a.canFlip {
            m.addItem(.separator())
            item("Voltear horizontal", "h", .shift, #selector(menuTransform(_:)), tag: 0)
            item("Voltear vertical", "v", .shift, #selector(menuTransform(_:)), tag: 1)
            item("Girar 90°", "r", .shift, #selector(menuTransform(_:)), tag: 2)
        }
        m.addItem(.separator())
        let colors = NSMenu()
        for (k, c) in Palette.colors.enumerated() {
            let it = NSMenuItem(title: "", action: #selector(menuColor(_:)), keyEquivalent: "")
            it.target = self
            it.tag = k
            it.image = NSImage(size: CGSize(width: 14, height: 14), flipped: false) { r in
                c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
                NSColor.separatorColor.setStroke(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).stroke()
                return true
            }
            it.title = k < Self.colorNames.count ? Self.colorNames[k] : "Color \(k + 1)"
            if single && c.isEqual(a.color) { it.state = .on }
            colors.addItem(it)
        }
        let colorItem = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        colorItem.submenu = colors
        m.addItem(colorItem)
        let sizes = NSMenu()
        for (k, name) in ["Fino", "Medio", "Grueso", "Muy grueso"].enumerated() {
            let it = NSMenuItem(title: name, action: #selector(menuSize(_:)), keyEquivalent: "\(k + 1)")
            it.keyEquivalentModifierMask = []
            it.target = self
            it.tag = k
            sizes.addItem(it)
        }
        let sizeItem = NSMenuItem(title: a.keepsAspect ? "Tamaño" : "Grosor", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizes
        m.addItem(sizeItem)
        return m
    }

    @objc private func menuEditText() { if let i = selected { beginText(at: doc.annotations[i].start, editing: i) } }
    @objc private func menuCopy() { copySelection() }
    @objc private func menuOrder(_ sender: NSMenuItem) { reorderSelection(sender.tag) }
    @objc private func menuTransform(_ sender: NSMenuItem) { transformSelection(sender.tag) }
    @objc private func menuColor(_ sender: NSMenuItem) {
        applyToSelection { $0.color = Palette.colors[sender.tag] }
    }
    @objc private func menuSize(_ sender: NSMenuItem) {
        let l = sender.tag
        applyToSelection { a in
            a.width = Palette.strokePoints[l] * self.doc.scale
            if a.fontSize > 0 { a.fontSize = Palette.fontPoints[l] * self.doc.scale }
        }
    }

    // MARK: - Acciones sobre la selección

    private var pasteOffset: CGVector { CGVector(dx: 12 * doc.scale, dy: 12 * doc.scale) }

    private var selectedAnnotations: [Annotation] { selection.filter { $0 < doc.annotations.count }.map { doc.annotations[$0] } }

    /// Añade copias encima de todo y las deja seleccionadas.
    private func insertCopies(_ list: [Annotation]) {
        let start = doc.annotations.count
        doc.annotations += list
        selection = IndexSet(start..<doc.annotations.count)
    }

    @objc(menuDuplicate) func duplicateSelection() {
        let list = selectedAnnotations
        guard !list.isEmpty else { return }
        doc.checkpoint()
        insertCopies(list.map { var a = $0; a.move(by: pasteOffset); return a })
        controller?.documentChanged()
    }

    @objc(menuDelete) func deleteSelection() {
        guard !selectedAnnotations.isEmpty else { return }
        doc.checkpoint()
        for i in selection.reversed() where i < doc.annotations.count { doc.annotations.remove(at: i) }
        selection = []
        controller?.documentChanged()
    }

    /// Devuelve false si no hay nada seleccionado (⌘C copia entonces la imagen).
    @discardableResult func copySelection() -> Bool {
        let list = selectedAnnotations
        guard !list.isEmpty else { return false }
        Self.clipboard = list.map { var a = $0; a.move(by: pasteOffset); return a }
        return true
    }

    @objc(menuCut) func cutSelection() {
        let list = selectedAnnotations
        guard !list.isEmpty else { return }
        deleteSelection()
        Self.clipboard = list   // cortar y pegar lo devuelve a su sitio
    }

    @objc(menuPaste) func paste() {
        guard !Self.clipboard.isEmpty else { return }
        if tool != .select { controller?.select(tool: .select) }
        doc.checkpoint()
        insertCopies(Self.clipboard)
        Self.clipboard = Self.clipboard.map { var a = $0; a.move(by: pasteOffset); return a }
        controller?.documentChanged()
    }

    func selectAll() {
        guard !doc.annotations.isEmpty else { return }
        if tool != .select { controller?.select(tool: .select) }
        selection = IndexSet(doc.annotations.indices)
    }

    /// 2 al frente, 1 adelante, -1 atrás, -2 al fondo.
    func reorderSelection(_ step: Int) {
        guard let i = selected, i < doc.annotations.count else { return }
        let last = doc.annotations.count - 1
        let j = switch step { case 2: last; case -2: 0; default: min(max(i + step, 0), last) }
        guard j != i else { return }
        doc.checkpoint()
        doc.annotations.insert(doc.annotations.remove(at: i), at: j)
        selected = j
        controller?.documentChanged()
    }

    /// 0 voltear horizontal, 1 voltear vertical, 2 girar 90°.
    func transformSelection(_ kind: Int) {
        guard let i = selected, i < doc.annotations.count, doc.annotations[i].canFlip else { return }
        doc.checkpoint()
        switch kind {
        case 0: doc.annotations[i].flip(horizontal: true)
        case 1: doc.annotations[i].flip(horizontal: false)
        default: doc.annotations[i].rotate90()
        }
        controller?.documentChanged()
    }

    /// ⌘ + flechas: agranda o encoge desde la esquina inferior derecha (o mueve el extremo de una flecha).
    private func resizeSelection(by v: CGVector) {
        guard let i = selected, i < doc.annotations.count else { return }
        let a = doc.annotations[i]
        let r: Annotation
        if a.usesEndpoints {
            r = a.resized(.endpoint(a.points.count - 1), to: CGPoint(x: a.end.x + v.dx, y: a.end.y + v.dy), constrain: false)
        } else {
            let f = a.frame
            guard f.width + v.dx >= 2 || v.dx >= 0, f.height + v.dy >= 2 || v.dy >= 0 else { return }
            r = a.resized(.box(4), to: CGPoint(x: f.maxX + v.dx, y: f.maxY + v.dy), constrain: false)
        }
        doc.checkpoint()
        doc.annotations[i] = r
        controller?.documentChanged()
    }

    // MARK: - Teclado

    override func keyDown(with event: NSEvent) {
        guard !dragging else { return }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        switch event.keyCode {
        case 53: // Esc
            if tool == .crop { pendingCrop = doc.crop; controller?.select(tool: .arrow) }
            else if !selection.isEmpty { selection = [] }
            else { controller?.escape() }
            return
        case 36, 76: // ⏎
            if tool == .crop { commitCrop(); controller?.select(tool: .arrow) } else { controller?.copyAndClose() }
            return
        case 51, 117: // borrar
            deleteSelection()
            return
        case 48: // Tab / ⇧Tab recorre las anotaciones
            guard !doc.annotations.isEmpty else { return }
            let n = doc.annotations.count
            let back = event.modifierFlags.contains(.shift)
            let next = selected.map { (($0 + (back ? -1 : 1)) % n + n) % n } ?? (back ? n - 1 : 0)
            if tool != .select { controller?.select(tool: .select) }
            selected = next
            return
        case 123, 124, 125, 126: // flechas: mover; ⌘ + flechas: redimensionar
            if !selection.isEmpty {
                let step: CGFloat = (event.modifierFlags.contains(.shift) ? 10 : 1) * doc.scale
                let v: CGVector = [123: CGVector(dx: -step, dy: 0), 124: CGVector(dx: step, dy: 0),
                                   125: CGVector(dx: 0, dy: step), 126: CGVector(dx: 0, dy: -step)][event.keyCode]!
                if flags.contains(.command) { resizeSelection(by: v); return }
                doc.checkpoint()
                for i in selection where i < doc.annotations.count { doc.annotations[i].move(by: v) }
                needsDisplay = true
            }
            return
        default: break
        }
        // ⇧H / ⇧V / ⇧R voltean o giran la selección (si no hay, siguen eligiendo herramienta).
        if flags.isEmpty, event.modifierFlags.contains(.shift), let i = selected, i < doc.annotations.count,
           doc.annotations[i].canFlip, let k = ["h": 0, "v": 1, "r": 2][event.charactersIgnoringModifiers?.lowercased() ?? ""] {
            transformSelection(k)
            return
        }
        guard flags.isEmpty, let ch = event.charactersIgnoringModifiers?.lowercased() else { super.keyDown(with: event); return }
        if let t = Tool.allCases.first(where: { $0.key == ch }) {
            controller?.select(tool: t)
        } else if let n = Int(ch), (1...4).contains(n) {
            controller?.select(size: n - 1)
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - Recorte

    func commitCrop() {
        guard pendingCrop.width >= 8, pendingCrop.height >= 8, pendingCrop.integral != doc.crop else { return }
        doc.checkpoint()
        doc.crop = pendingCrop.integral
        controller?.documentChanged()
    }

    // MARK: - Texto

    func beginText(at p: CGPoint, editing index: Int?) {
        commitText()
        let t = transform
        let existing = index.map { doc.annotations[$0] }
        let size = (existing?.fontSize ?? fontSize) * t.scale
        let f = NSTextField(string: existing?.text ?? "")
        f.isBordered = false
        f.drawsBackground = true
        f.backgroundColor = NSColor.black.withAlphaComponent(0.25)
        f.focusRingType = .none
        f.font = .systemFont(ofSize: size, weight: .bold)
        f.textColor = existing?.color ?? color
        f.delegate = self
        f.target = self
        f.action = #selector(textCommitted)
        f.cell?.wraps = false
        f.cell?.isScrollable = true
        f.placeholderString = "Escribe…"
        let vp = toView(p)
        f.frame = CGRect(x: vp.x - 2, y: vp.y, width: max(160, size * 8), height: ceil(size * 1.35))
        addSubview(f)
        textField = f
        textAnchor = p
        editingIndex = index
        window?.makeFirstResponder(f)
        needsDisplay = true
    }

    @objc private func textCommitted() {
        commitText()
        window?.makeFirstResponder(self)
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    func controlTextDidChange(_ obj: Notification) {
        guard let f = textField else { return }
        let w = (f.stringValue as NSString).size(withAttributes: [.font: f.font as Any]).width + 30
        f.frame.size.width = max(160, w)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) {
            if editingIndex == nil { textField?.stringValue = "" }
            textCommitted()
            return true
        }
        return false
    }

    func commitText() {
        guard let f = textField else { return }
        textField = nil
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        f.removeFromSuperview()
        if let i = editingIndex {
            if s != doc.annotations[i].text {   // sin cambios no hay paso de deshacer
                doc.checkpoint()
                if s.isEmpty { doc.annotations.remove(at: i); selection = [] } else { doc.annotations[i].text = s }
            }
        } else if !s.isEmpty {
            doc.checkpoint()
            doc.annotations.append(Annotation(tool: .text, points: [textAnchor], color: color, width: strokeWidth,
                                              text: s, fontSize: fontSize))
        }
        editingIndex = nil
        controller?.documentChanged()
        needsDisplay = true
    }

    private func applyToSelection(_ change: (inout Annotation) -> Void) {
        guard !selectedAnnotations.isEmpty else { return }
        doc.checkpoint()
        for i in selection where i < doc.annotations.count { change(&doc.annotations[i]) }
        needsDisplay = true
    }
}
