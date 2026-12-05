import AppKit

/// Imagen flotante siempre visible. Arrastrar mueve, rueda = zoom, ⌥+rueda = opacidad, doble clic o Esc cierra.
@MainActor
final class PinPanel: NSPanel {
    private static var all: [PinPanel] = []
    let image: CGImage
    let scale: CGFloat

    static func show(image: CGImage, scale: CGFloat, frame: CGRect? = nil) {
        let p = PinPanel(image: image, scale: scale, frame: frame)
        all.append(p)
        p.makeKeyAndOrderFront(nil)
    }

    init(image: CGImage, scale: CGFloat, frame: CGRect?) {
        self.image = image
        self.scale = scale
        let screen = screenUnderMouse().visibleFrame
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, screen.width * 0.6 / size.width, screen.height * 0.6 / size.height)
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let rect = frame ?? CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                                   width: size.width, height: size.height)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        contentAspectRatio = size
        contentView = PinView(frame: CGRect(origin: .zero, size: rect.size), panel: self)
    }

    override var canBecomeKey: Bool { true }

    override func close() {
        super.close()
        PinPanel.all.removeAll { $0 === self }
    }

    func zoom(by factor: CGFloat) {
        let f = frame
        let w = max(60, f.width * factor), h = w * f.height / f.width
        setFrame(CGRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h), display: true)
    }

    @objc func copyImage() { Clipboard.copy(image, scale: scale); Toast.show("Copiado al portapapeles") }
    @objc func openInEditor() { EditorController.open(image: image, scale: scale); close() }
    @objc func setOpacity(_ sender: NSMenuItem) { alphaValue = CGFloat(sender.tag) / 100 }
    @objc func closePin() { close() }
}

@MainActor
private final class PinView: NSView {
    unowned let panel: PinPanel

    init(frame: CGRect, panel: PinPanel) {
        self.panel = panel
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        NSImage(cgImage: panel.image, size: bounds.size).draw(in: bounds)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { panel.close(); return }
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let d = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)
        if event.modifierFlags.contains(.option) {
            panel.alphaValue = min(1, max(0.15, panel.alphaValue + d))
        } else {
            panel.zoom(by: 1 + d)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { panel.close(); return }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c" { panel.copyImage(); return }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Copiar", action: #selector(PinPanel.copyImage), keyEquivalent: "").target = panel
        m.addItem(withTitle: "Abrir en el editor", action: #selector(PinPanel.openInEditor), keyEquivalent: "").target = panel
        let op = NSMenu()
        for v in [100, 75, 50, 25] {
            let i = op.addItem(withTitle: "\(v) %", action: #selector(PinPanel.setOpacity(_:)), keyEquivalent: "")
            i.tag = v
            i.target = panel
        }
        m.addItem(withTitle: "Opacidad", action: nil, keyEquivalent: "").submenu = op
        m.addItem(.separator())
        m.addItem(withTitle: "Cerrar", action: #selector(PinPanel.closePin), keyEquivalent: "").target = panel
        return m
    }
}
