import AppKit
import ApplicationServices
import ScreenCaptureKit

/// Captura con desplazamiento: graba la zona elegida mientras se desplaza (a mano o con auto-scroll)
/// y une los fotogramas en una sola imagen alta.
@MainActor
final class ScrollCaptureController: NSObject {
    private static var current: ScrollCaptureController?

    private let screen: NSScreen
    private let rect: CGRect          // puntos, relativo a la pantalla (origen abajo-izquierda)
    private var filter: SCContentFilter?
    private var config = SCStreamConfiguration()
    private var scale: CGFloat = 2
    private var stitcher: ScrollStitcher?
    private var running = true
    private var auto = false
    private var stillFrames = 0
    private var lostFrames = 0
    private var autoStep: CGFloat = 0.45   // fracción del alto de la zona por paso de auto-scroll
    private var skipNextScroll = false
    private var failedGrabs = 0

    private var frameWindow: NSWindow!
    private var panel: ScrollPanel!
    private let label = NSTextField(labelWithString: "Preparando…")
    private var autoButton: NSButton!

    static func start(screen: NSScreen, rect: CGRect) {
        guard current == nil else { return }
        let c = ScrollCaptureController(screen: screen, rect: rect.integral)
        current = c
        c.showUI()
        Task { @MainActor in await c.run() }
    }

    private init(screen: NSScreen, rect: CGRect) {
        self.screen = screen
        self.rect = rect
        super.init()
    }

    private var globalRect: CGRect { rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }

    // MARK: - Interfaz

    private func showUI() {
        frameWindow = NSWindow(contentRect: globalRect.insetBy(dx: -4, dy: -4), styleMask: .borderless, backing: .buffered, defer: false)
        frameWindow.isOpaque = false
        frameWindow.backgroundColor = .clear
        frameWindow.ignoresMouseEvents = true
        frameWindow.level = .statusBar
        frameWindow.hasShadow = false
        frameWindow.isReleasedWhenClosed = false
        frameWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        frameWindow.contentView = FrameBorderView()
        frameWindow.orderFrontRegardless()

        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let icon = NSImageView(image: symbolImage("arrow.down.doc", "Desplazamiento", size: 15))
        icon.contentTintColor = .white
        autoButton = button("Auto-scroll", "arrow.down.circle", #selector(toggleAuto))
        autoButton.setButtonType(.pushOnPushOff)
        autoButton.toolTip = "Desplaza solo hasta el final (A). Necesita permiso de Accesibilidad."
        let done = button("Listo", "checkmark", #selector(finish))
        done.keyEquivalent = "\r"
        done.toolTip = "Terminar y abrir en el editor (⏎)"
        let cancel = button("Cancelar", "xmark", #selector(cancel))
        cancel.toolTip = "Cancelar (Esc)"

        let stack = NSStackView(views: [icon, label, autoButton, done, cancel])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 8)
        label.widthAnchor.constraint(greaterThanOrEqualToConstant: 230).isActive = true

        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.appearance = NSAppearance(named: .vibrantDark)
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 12
        fx.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            stack.topAnchor.constraint(equalTo: fx.topAnchor),
            stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        let size = stack.fittingSize
        let g = globalRect, vis = screen.visibleFrame
        var origin = CGPoint(x: g.midX - size.width / 2, y: g.minY - size.height - 12)
        if origin.y < vis.minY { origin.y = g.maxY + 12 }
        if origin.y + size.height > vis.maxY { origin.y = g.minY + 12 }
        origin.x = min(max(origin.x, vis.minX + 8), vis.maxX - size.width - 8)

        panel = ScrollPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.controller = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = fx
        panel.makeKeyAndOrderFront(nil)
    }

    private func button(_ title: String, _ symbol: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, image: symbolImage(symbol, title, size: 12), target: self, action: action)
        b.imagePosition = .imageLeading
        b.bezelStyle = .push
        b.controlSize = .small
        return b
    }

    private func setStatus(_ text: String) { label.stringValue = text }

    // MARK: - Bucle de captura

    private func prepare() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let d = content.displays.first(where: { $0.displayID == displayID(of: screen) }) else { throw CaptureError.noDisplay }
        let own = content.applications.filter { $0.processID == getpid() }
        let f = SCContentFilter(display: d, excludingApplications: own, exceptingWindows: [])
        scale = CGFloat(f.pointPixelScale)
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: rect.minX, y: screen.frame.height - rect.maxY, width: rect.width, height: rect.height)
        cfg.width = Int(rect.width * scale)
        cfg.height = Int(rect.height * scale)
        cfg.showsCursor = false
        cfg.captureResolution = .best
        filter = f
        config = cfg
    }

    private func grab() async -> CGImage? {
        guard let filter else { return nil }
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private func run() async {
        do { try await prepare() } catch {
            Toast.show("No se pudo iniciar: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            close()
            return
        }
        guard let first = await grab() else { cancel(); return }
        let st = ScrollStitcher(first: first)
        stitcher = st
        setStatus("Desplázate despacio hacia abajo…")

        while running {
            if auto {
                if skipNextScroll { skipNextScroll = false } else { postScroll(autoStep) }
                try? await Task.sleep(nanoseconds: 350_000_000)
            } else {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard running else { continue }
            guard let frame = await grab() else {
                // Pantalla bloqueada, desconectada o sin permiso: no seguir desplazando a ciegas.
                failedGrabs += 1
                if failedGrabs >= 10 {
                    Toast.show("La captura dejó de responder: se guardó lo capturado", symbol: "exclamationmark.triangle.fill", duration: 3)
                    finish()
                    return
                }
                continue
            }
            failedGrabs = 0
            switch st.add(frame) {
            case .moved:
                stillFrames = 0
                lostFrames = 0
                setStatus("\(Int(CGFloat(st.contentHeight) / scale)) pt capturados")
            case .same:
                stillFrames += 1
                if auto && stillFrames >= 4 { finish(); return }
            case .lost:
                if st.isFull { setStatus("Altura máxima alcanzada"); finish(); return }
                stillFrames = 0
                lostFrames += 1
                if auto {
                    // Seguir bajando alejaría aún más el contenido del último fotograma bueno:
                    // deshacer el paso y seguir con pasos más cortos.
                    postScroll(-autoStep)
                    autoStep = max(0.1, autoStep / 2)
                    skipNextScroll = true
                    if lostFrames >= 3 {
                        toggleAuto()
                        setStatus("Auto-scroll detenido: desplázate a mano despacio")
                    }
                } else {
                    setStatus("Muy rápido: vuelve un poco hacia arriba")
                }
            }
        }
    }

    // MARK: - Auto-scroll

    @objc private func toggleAuto() {
        if !auto {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            guard AXIsProcessTrustedWithOptions(opts) else {
                autoButton.state = .off
                Toast.show("Activa Nitidel en Accesibilidad para el auto-scroll", symbol: "hand.raised.fill", duration: 3)
                return
            }
            let mainH = NSScreen.screens.first?.frame.height ?? 0
            CGWarpMouseCursorPosition(CGPoint(x: globalRect.midX, y: mainH - globalRect.midY))
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        auto.toggle()
        stillFrames = 0
        lostFrames = 0
        autoStep = 0.45
        skipNextScroll = false
        autoButton.state = auto ? .on : .off
    }

    /// Desplaza `fraction` del alto de la zona: positivo hacia abajo, negativo hacia arriba.
    private func postScroll(_ fraction: CGFloat) {
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let amount = Int32((max(40, rect.height * abs(fraction)) * (fraction < 0 ? 1 : -1)).rounded())
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: amount,
                              wheel2: 0, wheel3: 0) else { return }
        e.location = CGPoint(x: globalRect.midX, y: mainH - globalRect.midY)
        e.post(tap: .cghidEventTap)
    }

    // MARK: - Fin

    @objc func finish() {
        guard running else { return }
        running = false
        let img = stitcher?.image()
        close()
        guard let img else { return }
        playCaptureSound()
        EditorController.open(image: img, scale: scale)
    }

    @objc func cancel() {
        running = false
        close()
    }

    func keyPressed(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: cancel(); return true
        case 36, 76: finish(); return true
        default:
            if event.charactersIgnoringModifiers?.lowercased() == "a" { autoButton.performClick(nil); return true }
            return false
        }
    }

    private func close() {
        frameWindow?.orderOut(nil)
        panel?.orderOut(nil)
        ScrollCaptureController.current = nil
    }
}

private final class ScrollPanel: NSPanel {
    weak var controller: ScrollCaptureController?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if controller?.keyPressed(event) != true { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { controller?.cancel() }
}

private final class FrameBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
        p.lineWidth = 3
        p.setLineDash([8, 5], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        p.stroke()
    }
}
