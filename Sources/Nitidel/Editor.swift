import AppKit
import UniformTypeIdentifiers

@MainActor
final class EditorWindow: NSWindow {
    weak var controller: EditorController?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), let c = controller,
              !(firstResponder is NSTextView),
              let ch = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        // ⌘[ / ⌘] (con ⌥, hasta el fondo o el frente): tecla física, así funciona en cualquier distribución.
        if event.keyCode == 30 || event.keyCode == 33 {
            let step = event.modifierFlags.contains(.option) ? 2 : 1
            c.canvas.reorderSelection(event.keyCode == 30 ? step : -step)
            return true
        }
        switch ch {
        case "d": c.canvas.duplicateSelection()
        case "c":   // con algo seleccionado copia las anotaciones
            if c.canvas.copySelection() { Toast.show("Copiado: \(c.canvas.selection.count) \(c.canvas.selection.count == 1 ? "elemento" : "elementos")") }
            else { c.copyImage() }
        case "x": c.canvas.cutSelection()
        case "v": c.canvas.paste()
        case "a": c.canvas.selectAll()
        case "s": shift ? c.saveAs() : c.save()
        case "z": shift ? c.redo() : c.undo()
        case "t": c.copyText()
        case "r": c.autoRedact()
        case "b": c.toggleBackdrop()
        case "p": c.pin()
        case "w": close()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

@MainActor
final class EditorController: NSObject, NSWindowDelegate, NSDraggingSource {
    private static var openEditors: [EditorController] = []

    let doc: EditorDocument
    let window: EditorWindow
    let canvas: CanvasView
    private var toolButtons: [NSButton] = []
    private var colorButtons: [NSButton] = []
    private var sizeControl: NSSegmentedControl!
    private var backdropSwitch: NSSwitch!
    private var presetPopup: NSPopUpButton!
    private let titleLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private var closingPNG: Data?

    static func open(image: CGImage, scale: CGFloat, backdrop: Bool = false) {
        let c = EditorController(image: image, scale: scale, backdrop: backdrop)
        openEditors.append(c)
        c.show()
    }

    init(image: CGImage, scale: CGFloat, backdrop: Bool) {
        doc = EditorDocument(image: image, scale: scale)
        doc.backdrop = Backdrop(enabled: backdrop, preset: Prefs.backdropPreset)
        canvas = CanvasView(doc: doc)
        window = EditorWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init()
        canvas.controller = self
        window.controller = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = CGSize(width: 800, height: 480)
        window.collectionBehavior = [.fullScreenPrimary]
        buildUI()
        sizeWindow()
        documentChanged()
    }

    // MARK: - Interfaz

    private func buildUI() {
        let root = NSView()
        window.contentView = root

        // Franja superior: deja sitio a los semáforos y permite arrastrar la ventana.
        let top = Surface(fill: Theme.panel, edges: [.minYEdge])
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = Theme.text
        titleLabel.lineBreakMode = .byTruncatingMiddle

        // Barra de herramientas flotante, como en Figma.
        var tools: [NSView] = []
        for t in Tool.allCases {
            let b = FlatButton(icon: t.symbol, label: nil, target: self, action: #selector(toolClicked(_:)))
            b.setButtonType(.pushOnPushOff)
            b.tag = t.rawValue
            b.toolTip = "\(t.title)  (\(t.key.uppercased()))\n\(t.summary)"
            b.setAccessibilityLabel(t.title)
            b.setAccessibilityHelp(t.summary)
            toolButtons.append(b)
            tools.append(b)
            if t == .select || t == .counter { tools.append(rule(vertical: true)) }
        }
        let toolStack = NSStackView(views: tools)
        toolStack.spacing = 2
        let toolbar = Surface(fill: Theme.panel, radius: 12, floating: true)
        toolbar.addSubview(toolStack)

        // Panel de propiedades a la derecha.
        var colors: [NSView] = []
        for (i, c) in Palette.colors.enumerated() {
            let b = NSButton(image: swatch(c, selected: i == 0), target: self, action: #selector(colorClicked(_:)))
            b.isBordered = false
            b.tag = i
            b.toolTip = c.hexString
            b.setAccessibilityLabel("Color \(c.hexString)")
            colorButtons.append(b)
            colors.append(b)
        }
        let swatches = NSStackView(views: colors)
        swatches.spacing = 4
        sizeControl = NSSegmentedControl(labels: ["S", "M", "L", "XL"], trackingMode: .selectOne,
                                         target: self, action: #selector(sizeClicked(_:)))
        sizeControl.selectedSegment = 1
        sizeControl.segmentDistribution = .fillEqually
        sizeControl.toolTip = "Grosor / tamaño de texto (1–4)"

        backdropSwitch = NSSwitch()
        backdropSwitch.controlSize = .mini
        backdropSwitch.target = self
        backdropSwitch.action = #selector(toggleBackdrop)
        backdropSwitch.toolTip = "Fondo bonito para compartir (⌘B)"
        presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        presetPopup.addItems(withTitles: Backdrop.presets.map(\.name))
        presetPopup.selectItem(at: doc.backdrop.preset)
        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)
        presetPopup.toolTip = "Estilo del fondo"

        let drag = DragHandle(icon: "hand.draw", label: "Arrastrar a otra app", target: nil, action: nil)
        drag.toolTip = "Arrastra la imagen a otra app (también ⌘ + arrastrar sobre la captura)"
        drag.controller = self
        let copy = FlatButton(icon: "doc.on.doc", label: "Copiar imagen", shortcut: "⌘C", target: self, action: #selector(copyImage))
        copy.primary = true
        copy.toolTip = "Copiar (⌘C) · Esc copia y cierra"

        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        sizeLabel.textColor = Theme.secondary
        let fondoHeader = NSStackView(views: [heading("Fondo"), NSView(), backdropSwitch])
        let sections: [[NSView]] = [
            [heading("Captura"), sizeLabel],
            [heading("Trazo"), swatches, sizeControl],
            [fondoHeader, presetPopup],
            [heading("Texto"),
             row("text.viewfinder", "Copiar texto", "⌘T", "Copiar texto de la captura (⌘T)", #selector(copyText)),
             row("eye.slash", "Ocultar datos sensibles", "⌘R", "Ocultar emails, teléfonos, tokens… (⌘R)", #selector(autoRedact))],
            [heading("Exportar"),
             row("pin", "Fijar en pantalla", "⌘P", "Fijar en pantalla (⌘P)", #selector(pin)),
             drag,
             row("square.and.arrow.down", "Guardar", "⌘S", "Guardar (⌘S) · Guardar como (⇧⌘S)", #selector(save)),
             copy],
        ]
        var panelViews: [NSView] = []
        for (i, views) in sections.enumerated() {
            if i > 0 { panelViews.append(rule(vertical: false)) }
            let s = NSStackView(views: views)
            s.orientation = .vertical
            s.alignment = .leading
            s.spacing = 8
            s.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 14, right: 16)
            if let first = views.first, first !== fondoHeader { s.setCustomSpacing(10, after: first) }
            for v in views.dropFirst() where v !== sizeLabel && v !== swatches {
                v.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -32).isActive = true
            }
            fondoHeader.widthAnchor.constraint(equalToConstant: Self.panelWidth - 32).isActive = true
            panelViews.append(s)
        }
        let panelStack = NSStackView(views: panelViews)
        panelStack.orientation = .vertical
        panelStack.spacing = 0
        for v in panelViews { v.widthAnchor.constraint(equalTo: panelStack.widthAnchor).isActive = true }

        let hints = NSTextField(wrappingLabelWithString: "Esc copia y cierra\n⌘Z deshacer   ⇧⌘Z rehacer\nClic derecho: duplicar, capas, voltear…")
        hints.font = .systemFont(ofSize: 11)
        hints.textColor = Theme.secondary
        let panel = Surface(fill: Theme.panel, edges: [.minXEdge])
        for v in [panelStack, hints] as [NSView] { panel.addSubview(v) }

        for v in [canvas, top, panel, toolbar, toolStack, panelStack, hints, titleLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        for v in [canvas, top, panel, toolbar] as [NSView] { root.addSubview(v) }
        top.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: root.topAnchor),
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 38),
            titleLabel.centerXAnchor.constraint(equalTo: top.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: top.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: top.leadingAnchor, constant: 84),

            panel.topAnchor.constraint(equalTo: top.bottomAnchor),
            panel.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            panel.widthAnchor.constraint(equalToConstant: Self.panelWidth),
            panelStack.topAnchor.constraint(equalTo: panel.topAnchor),
            panelStack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 1),
            panelStack.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            hints.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 17),
            hints.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16),
            hints.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),

            canvas.topAnchor.constraint(equalTo: top.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: panel.leadingAnchor),
            canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            toolbar.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            toolbar.bottomAnchor.constraint(equalTo: canvas.bottomAnchor, constant: -4),
            toolStack.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: Surface.shadowMargin + 6),
            toolStack.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: -Surface.shadowMargin - 6),
            toolStack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: Surface.shadowMargin + 6),
            toolStack.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -Surface.shadowMargin - 6),
        ])
        select(tool: .arrow)
    }

    static let panelWidth: CGFloat = 240

    private func heading(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 11, weight: .semibold)
        l.textColor = Theme.text
        return l
    }

    private func row(_ symbol: String, _ label: String, _ shortcut: String, _ tip: String, _ action: Selector) -> FlatButton {
        let b = FlatButton(icon: symbol, label: label, shortcut: shortcut, target: self, action: action)
        b.toolTip = tip
        return b
    }

    private func rule(vertical: Bool) -> NSView {
        let v = Surface(fill: Theme.border)
        v.translatesAutoresizingMaskIntoConstraints = false
        if vertical {
            v.widthAnchor.constraint(equalToConstant: 1).isActive = true
            v.heightAnchor.constraint(equalToConstant: 20).isActive = true
        } else {
            v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        }
        return v
    }

    private func swatch(_ c: NSColor, selected: Bool) -> NSImage {
        NSImage(size: CGSize(width: 22, height: 22), flipped: false) { r in
            if selected {
                Theme.accent.setStroke()
                let ring = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
                ring.lineWidth = 2
                ring.stroke()
            }
            let chip = NSBezierPath(roundedRect: r.insetBy(dx: 4, dy: 4), xRadius: 3, yRadius: 3)
            c.setFill()
            chip.fill()
            Theme.border.setStroke()
            chip.lineWidth = 1
            chip.stroke()
            return true
        }
    }

    private func sizeWindow() {
        let screen = screenUnderMouse().visibleFrame
        let L = Renderer.layout(crop: doc.crop, backdrop: doc.backdrop.enabled)
        let natural = CGSize(width: L.size.width / doc.scale + 48 + Self.panelWidth,
                             height: L.size.height / doc.scale + 38 + CanvasView.insets.top + CanvasView.insets.bottom)
        let w = min(max(natural.width, 860), screen.width * 0.9)
        let h = min(max(natural.height, 540), screen.height * 0.9)
        window.setFrame(CGRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h), display: false)
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    func documentChanged() {
        let size = Renderer.layout(crop: doc.crop, backdrop: doc.backdrop.enabled).size
        sizeLabel.stringValue = "\(Int(size.width)) × \(Int(size.height)) px"
        titleLabel.stringValue = doc.fileURL?.lastPathComponent ?? "Captura sin guardar"
        backdropSwitch?.state = doc.backdrop.enabled ? .on : .off
        presetPopup?.isEnabled = doc.backdrop.enabled
        window.title = "Nitidel — \(Int(size.width))×\(Int(size.height))"
        canvas.needsDisplay = true
    }

    // MARK: - Herramientas

    func select(tool: Tool) {
        canvas.tool = tool
        for b in toolButtons { b.state = b.tag == tool.rawValue ? .on : .off }
    }

    func select(size: Int) {
        sizeControl.selectedSegment = size
        canvas.sizeLevel = size
    }

    @objc private func toolClicked(_ sender: NSButton) {
        select(tool: Tool(rawValue: sender.tag) ?? .arrow)
        window.makeFirstResponder(canvas)
    }

    @objc private func colorClicked(_ sender: NSButton) {
        canvas.color = Palette.colors[sender.tag]
        for (i, b) in colorButtons.enumerated() { b.image = swatch(Palette.colors[i], selected: i == sender.tag) }
        window.makeFirstResponder(canvas)
    }

    @objc private func sizeClicked(_ sender: NSSegmentedControl) {
        canvas.sizeLevel = sender.selectedSegment
        window.makeFirstResponder(canvas)
    }

    @objc func toggleBackdrop() {
        canvas.commitText()
        doc.checkpoint()
        doc.backdrop.enabled.toggle()
        documentChanged()
    }

    @objc private func presetChanged() {
        doc.checkpoint()
        doc.backdrop.preset = presetPopup.indexOfSelectedItem
        Prefs.backdropPreset = doc.backdrop.preset
        documentChanged()
        window.makeFirstResponder(canvas)
    }

    func undo() { if doc.undo() { canvas.selection = []; syncControls(); documentChanged() } }
    func redo() { if doc.redo() { canvas.selection = []; syncControls(); documentChanged() } }

    private func syncControls() { presetPopup.selectItem(at: doc.backdrop.preset) }

    // MARK: - Salida

    private func finalImage() -> CGImage? {
        canvas.commitText()
        if canvas.tool == .crop { select(tool: .arrow) }
        guard let img = Renderer.export(doc) else {
            Toast.show("No se pudo generar la imagen: es demasiado grande", symbol: "exclamationmark.triangle.fill", duration: 3)
            return nil
        }
        return img
    }

    /// La imagen final en PNG, codificada una sola vez para portapapeles y archivo.
    private func finalPNG() -> Data? {
        guard let img = finalImage() else { return nil }
        guard let png = ImageFile.data(img, scale: doc.scale) else {
            Toast.show("No se pudo generar la imagen: es demasiado grande", symbol: "exclamationmark.triangle.fill", duration: 3)
            return nil
        }
        return png
    }

    /// Guarda en la carpeta de capturas, reutilizando el mismo archivo durante toda la edición.
    @discardableResult
    private func persist(_ png: Data) -> URL? {
        let url = doc.fileURL ?? Naming.newFileURL()
        guard ImageFile.write(png, to: url) else {
            Toast.show("No se pudo guardar en \(url.deletingLastPathComponent().path)", symbol: "exclamationmark.triangle.fill")
            return nil
        }
        doc.fileURL = url
        titleLabel.stringValue = url.lastPathComponent
        Prefs.addRecent(url)
        return url
    }

    @objc func copyImage() {
        guard let png = finalPNG() else { return }
        Clipboard.copy(png: png)
        if Prefs.autoSave { persist(png) }
        Toast.show("Copiado al portapapeles")
    }

    func copyAndClose() {
        guard let png = finalPNG() else { return }
        Clipboard.copy(png: png)
        closingPNG = png   // windowWillClose la guarda sin volver a codificarla
        Toast.show(Prefs.autoSave ? "Copiado y guardado" : "Copiado al portapapeles")
        window.close()
    }

    func escape() {
        if Prefs.copyOnEsc { copyAndClose() } else { window.close() }
    }

    @objc func save() {
        guard let png = finalPNG(), let url = persist(png) else { return }
        Toast.show("Guardado: \(url.lastPathComponent)", symbol: "square.and.arrow.down.fill")
    }

    func saveAs() {
        guard let img = finalImage() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = (doc.fileURL ?? Naming.newFileURL()).lastPathComponent
        panel.directoryURL = Prefs.saveFolder
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            if ImageFile.write(img, scale: self.doc.scale, to: url) {
                Prefs.addRecent(url)
                Toast.show("Guardado: \(url.lastPathComponent)", symbol: "square.and.arrow.down.fill")
            }
        }
    }

    @objc func copyText() {
        canvas.commitText()
        // La imagen ya dibujada: lo tapado con bloques opacos no debe acabar en el texto copiado.
        guard let region = Renderer.export(doc) else { return }
        OCR.copyText(from: region)
    }

    @objc func autoRedact() {
        canvas.commitText()
        Toast.show("Buscando datos sensibles…", symbol: "eye.slash", duration: 10)
        OCR.recognize(doc.base) { [weak self] lines in
            guard let self else { return }
            let rects = OCR.sensitiveRects(lines)
                .filter { $0.intersects(self.doc.crop) }
                .filter { r in !self.doc.annotations.contains { $0.tool == .blur && $0.rect.contains(r) } }
            guard !rects.isEmpty else {
                Toast.show("No se detectaron datos sensibles", symbol: "checkmark.shield.fill")
                return
            }
            self.doc.checkpoint()
            for r in rects {
                self.doc.annotations.append(Annotation(tool: .blur, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)],
                                                       color: .black, width: 0, opaque: true))
            }
            self.documentChanged()
            Toast.show("\(rects.count) \(rects.count == 1 ? "dato oculto" : "datos ocultos") · ⌘Z para deshacer", symbol: "eye.slash.fill")
        }
    }

    @objc func pin() {
        guard let img = finalImage() else { return }
        PinPanel.show(image: img, scale: doc.scale)
        window.close()
    }

    // MARK: - Arrastrar fuera

    private func dragFileURL() -> URL? {
        guard let png = finalPNG() else { return nil }
        if Prefs.autoSave, let url = persist(png) { return url }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Nitidel", isDirectory: true)
        let url = dir.appendingPathComponent(Naming.newFileURL().lastPathComponent)
        return ImageFile.write(png, to: url) ? url : nil
    }

    func beginDrag(with event: NSEvent, from view: NSView) {
        guard let url = dragFileURL(), let img = NSImage(contentsOf: url) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let p = view.convert(event.locationInWindow, from: nil)
        let w: CGFloat = 160, h = w * img.size.height / max(img.size.width, 1)
        item.setDraggingFrame(CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), contents: img)
        view.beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    // MARK: - Ventana

    /// Con el autoguardado activo, cerrar de cualquier forma (⌘W, botón rojo, Esc) guarda la captura.
    func windowWillClose(_ notification: Notification) {
        canvas.commitText()
        if Prefs.autoSave, let png = closingPNG ?? finalPNG() { persist(png) }
        EditorController.openEditors.removeAll { $0 === self }
    }
}

private final class DragHandle: FlatButton {
    weak var controller: EditorController?
    override func mouseDown(with event: NSEvent) { controller?.beginDrag(with: event, from: self) }
}

/// Colores del editor, calcados de la interfaz de Figma (UI3) en claro y oscuro.
enum Theme {
    private static func dynamic(_ light: String, _ dark: String) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }
    }
    static let canvas = dynamic("#F5F5F5", "#1E1E1E")
    static let panel = dynamic("#FFFFFF", "#2C2C2C")
    static let border = dynamic("#E6E6E6", "#444444")
    static let hover = dynamic("#F0F0F0", "#383838")
    static let text = dynamic("#1E1E1E", "#FFFFFF")
    static let secondary = dynamic("#8C8C8C", "#A3A3A3")
    static let accent = NSColor(hex: "#0D99FF")
}

/// Superficie pintada en draw() (no con capas) para que siga el modo claro/oscuro y salga en el self-test.
final class Surface: NSView {
    static let shadowMargin: CGFloat = 12
    private let fill: NSColor
    private let radius: CGFloat
    private let floating: Bool
    private let edges: [CGRectEdge]

    init(fill: NSColor, radius: CGFloat = 0, floating: Bool = false, edges: [CGRectEdge] = []) {
        self.fill = fill
        self.radius = radius
        self.floating = floating
        self.edges = edges
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = floating ? bounds.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin) : bounds
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        if floating {
            NSGraphicsContext.saveGraphicsState()
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.18)
            s.shadowBlurRadius = 10
            s.shadowOffset = CGSize(width: 0, height: -3)
            s.set()
            fill.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            Theme.border.setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            fill.setFill()
            path.fill()
        }
        Theme.border.setFill()
        for e in edges { bounds.divided(atDistance: 1, from: e).slice.fill() }
    }
}

/// Botón plano de Figma: icono solo (herramientas) o fila con icono, texto y atajo (panel).
class FlatButton: NSButton {
    var primary = false { didSet { needsDisplay = true } }
    private let icon: String
    private let label: String?
    private let shortcut: String?
    private var hovering = false { didSet { needsDisplay = true } }
    private var hoverArea: NSTrackingArea?

    init(icon: String, label: String?, shortcut: String? = nil, target: AnyObject?, action: Selector?) {
        self.icon = icon
        self.label = label
        self.shortcut = shortcut
        super.init(frame: .zero)
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        setAccessibilityLabel(label)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: label == nil ? 32 : 28).isActive = true
        if label == nil { widthAnchor.constraint(equalToConstant: 32).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: label == nil ? 32 : NSView.noIntrinsicMetric, height: label == nil ? 32 : 28) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // Solo la nuestra: quitar todas borra también la que AppKit usa para mostrar el tooltip.
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let bg: NSColor? = primary ? (isHighlighted ? Theme.accent.blended(withFraction: 0.15, of: .black) : Theme.accent)
            : on ? Theme.accent : (isHighlighted || hovering) ? Theme.hover : nil
        if let bg {
            bg.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let ink: NSColor = primary || on ? .white : Theme.text
        let img = symbolImage(icon, label ?? icon, size: label == nil ? 14 : 12)
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [ink])) ?? NSImage()
        let s = img.size
        let x: CGFloat = label == nil ? (bounds.width - s.width) / 2 : 8 + (16 - s.width) / 2
        img.draw(in: CGRect(x: x.rounded(), y: ((bounds.height - s.height) / 2).rounded(), width: s.width, height: s.height))
        guard let label else { return }
        let font = NSFont.systemFont(ofSize: 11, weight: primary ? .semibold : .regular)
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: ink])
        text.draw(at: CGPoint(x: 32, y: ((bounds.height - text.size().height) / 2).rounded()))
        if let shortcut {
            let sc = NSAttributedString(string: shortcut, attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: primary ? NSColor.white.withAlphaComponent(0.75) : Theme.secondary])
            sc.draw(at: CGPoint(x: bounds.width - sc.size().width - 8, y: ((bounds.height - sc.size().height) / 2).rounded()))
        }
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }
}
