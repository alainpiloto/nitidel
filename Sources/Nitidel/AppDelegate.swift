import AppKit
import Carbon.HIToolbox
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!

    struct Action {
        let id: UInt32
        let title: String
        let symbol: String
        let keyCode: Int
        let key: String
        let urlName: String
        let run: () -> Void
    }

    /// Atajos ⌃⇧ + número: no chocan con los ⌘⇧3/4/5 del sistema ni con los habituales de otras apps de capturas.
    private lazy var actions: [Action] = [
        Action(id: 1, title: "Capturar área o ventana", symbol: "viewfinder", keyCode: kVK_ANSI_1, key: "1", urlName: "area") { [unowned self] in startOverlay(.edit) },
        Action(id: 2, title: "Pantalla completa", symbol: "display", keyCode: kVK_ANSI_2, key: "2", urlName: "fullscreen") { [unowned self] in captureFullscreen() },
        Action(id: 3, title: "Ventana activa", symbol: "macwindow", keyCode: kVK_ANSI_3, key: "3", urlName: "window") { [unowned self] in captureActiveWindow() },
        Action(id: 4, title: "Copiar texto de un área (OCR)", symbol: "text.viewfinder", keyCode: kVK_ANSI_4, key: "4", urlName: "ocr") { [unowned self] in startOverlay(.ocr) },
        Action(id: 5, title: "Repetir última área", symbol: "arrow.counterclockwise", keyCode: kVK_ANSI_5, key: "5", urlName: "repeat") { [unowned self] in repeatLastArea() },
        Action(id: 6, title: "Fijar área en pantalla", symbol: "pin", keyCode: kVK_ANSI_6, key: "6", urlName: "pin") { [unowned self] in startOverlay(.pin) },
        Action(id: 7, title: "Selector de color", symbol: "eyedropper", keyCode: kVK_ANSI_7, key: "7", urlName: "color") { [unowned self] in startOverlay(.color) },
        Action(id: 8, title: "Pantalla completa en 3 s", symbol: "timer", keyCode: kVK_ANSI_8, key: "8", urlName: "delayed") { [unowned self] in delayedCapture() },
        Action(id: 9, title: "Captura con desplazamiento", symbol: "arrow.down.doc", keyCode: kVK_ANSI_9, key: "9", urlName: "scroll") { [unowned self] in startOverlay(.scroll) },
    ]
    private var failedHotKeys: [String] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        setupMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let img = symbolImage("camera.viewfinder", "Nitidel", size: 15)
        img.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.toolTip = "Nitidel"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        for a in actions where !HotKeyCenter.shared.register(id: a.id, keyCode: a.keyCode, modifiers: controlKey | shiftKey, handler: a.run) {
            failedHotKeys.append("⌃⇧\(a.key) — \(a.title)")
        }
        if !failedHotKeys.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Algunos atajos ya los usa otra app"
            alert.informativeText = failedHotKeys.joined(separator: "\n") + "\n\nSiguen disponibles desde el icono de la barra de menús."
            alert.runModal()
        }
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
        if !Self.launchedSilently(notification) {
            Toast.show("Nitidel está en la barra de menús · ⌃⇧1 para capturar", symbol: "camera.viewfinder", duration: 3)
        }
    }

    private static func launchedSilently(_ notification: Notification) -> Bool {
        if let isDefault = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool, !isDefault {
            return true
        }
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == DescType(keyAELaunchedAsLogInItem) {
            return true
        }
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            Toast.show("Nitidel está en la barra de menús · ⌃⇧1 para capturar", symbol: "camera.viewfinder", duration: 2.5)
            statusItem.button?.performClick(nil)
        }
        return false
    }

    /// Menú Edición mínimo para que ⌘C/⌘V/⌘A funcionen dentro de los campos de texto.
    private func setupMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edición")
        edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    // MARK: - Menú de la barra

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for a in actions {
            let item = NSMenuItem(title: a.title, action: #selector(runAction(_:)), keyEquivalent: a.key)
            item.keyEquivalentModifierMask = [.control, .shift]
            item.image = symbolImage(a.symbol, a.title)
            item.tag = Int(a.id)
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        add(menu, "Abrir imagen del portapapeles", "doc.on.clipboard", #selector(openClipboard))
        add(menu, "Abrir imagen…", "photo", #selector(openFile))

        let recentsItem = NSMenuItem(title: "Recientes", action: nil, keyEquivalent: "")
        recentsItem.image = symbolImage("clock", "Recientes")
        let recents = NSMenu()
        let list = Prefs.recents.prefix(10)
        if list.isEmpty {
            recents.addItem(withTitle: "Sin capturas todavía", action: nil, keyEquivalent: "").isEnabled = false
        }
        for url in list {
            let i = NSMenuItem(title: url.deletingPathExtension().lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.representedObject = url
            i.target = self
            i.image = Thumbnail.image(for: url)
            recents.addItem(i)
        }
        recentsItem.submenu = recents
        menu.addItem(recentsItem)
        add(menu, "Abrir carpeta de capturas", "folder", #selector(openFolder))

        menu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Preferencias", action: nil, keyEquivalent: "")
        prefsItem.image = symbolImage("gearshape", "Preferencias")
        let prefs = NSMenu()
        toggle(prefs, "Guardar automáticamente cada captura", Prefs.autoSave, #selector(toggleAutoSave))
        toggle(prefs, "Esc copia al portapapeles y cierra", Prefs.copyOnEsc, #selector(toggleCopyOnEsc))
        toggle(prefs, "Fondo bonito en capturas de ventana", Prefs.windowBackdrop, #selector(toggleWindowBackdrop))
        toggle(prefs, "Sonido al capturar", Prefs.playSound, #selector(toggleSound))
        toggle(prefs, "Abrir al iniciar sesión", Prefs.launchAtLogin, #selector(toggleLogin))
        prefs.addItem(.separator())
        let folder = prefs.addItem(withTitle: "Carpeta: \(Prefs.saveFolder.lastPathComponent) — Cambiar…", action: #selector(chooseFolder), keyEquivalent: "")
        folder.target = self
        prefs.addItem(withTitle: "Permiso de Grabación de pantalla…", action: #selector(openPrivacy), keyEquivalent: "").target = self
        prefsItem.submenu = prefs
        menu.addItem(prefsItem)

        menu.addItem(.separator())
        add(menu, "Acerca de Nitidel", "info.circle", #selector(about))
        let quit = NSMenuItem(title: "Salir", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func add(_ menu: NSMenu, _ title: String, _ symbol: String, _ sel: Selector) {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.image = symbolImage(symbol, title)
        i.target = self
        menu.addItem(i)
    }

    private func toggle(_ menu: NSMenu, _ title: String, _ on: Bool, _ sel: Selector) {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.state = on ? .on : .off
        i.target = self
        menu.addItem(i)
    }

    @objc private func runAction(_ sender: NSMenuItem) {
        // Deja que el menú se cierre antes de congelar la pantalla.
        let id = UInt32(sender.tag)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.actions.first { $0.id == id }?.run()
        }
    }

    @objc private func toggleAutoSave() { Prefs.autoSave.toggle() }
    @objc private func toggleCopyOnEsc() { Prefs.copyOnEsc.toggle() }
    @objc private func toggleWindowBackdrop() { Prefs.windowBackdrop.toggle() }
    @objc private func toggleSound() { Prefs.playSound.toggle() }
    @objc private func toggleLogin() {
        let app = SMAppService.mainApp
        do {
            try app.status == .enabled ? app.unregister() : app.register()
        } catch {
            Toast.show("No se pudo cambiar el inicio de sesión: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 3)
        }
        // macOS puede pedir que el usuario apruebe la app en Ajustes antes de activarla.
        if app.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            Toast.show("Aprueba Nitidel en Ítems de inicio", symbol: "hand.raised.fill", duration: 3)
        }
    }

    @objc private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = Prefs.saveFolder
        p.prompt = "Usar esta carpeta"
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let url = p.url { Prefs.saveFolder = url }
    }

    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: Prefs.saveFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Prefs.saveFolder)
    }

    @objc private func openPrivacy() {
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "Capturas, anotaciones, OCR y ocultación automática de datos sensibles.\nAtajos: ⌃⇧1…9"),
        ])
    }

    @objc private func openClipboard() {
        guard let (img, scale) = Clipboard.image() else { Toast.show("No hay imagen en el portapapeles", symbol: "exclamationmark.triangle.fill"); return }
        EditorController.open(image: img, scale: scale)
    }

    @objc private func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url else { return }
        openImage(url)
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openImage(url)
    }

    private func openImage(_ url: URL) {
        guard let img = NSImage(contentsOf: url), let (cg, scale) = img.cgImageWithScale() else { return }
        EditorController.open(image: cg, scale: scale)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.isFileURL { openImage(url) }
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: s),
              let a = actions.first(where: { $0.urlName == url.host }) else { return }
        a.run()
    }

    // MARK: - Capturas

    private func ensurePermission() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Nitidel necesita permiso de Grabación de pantalla"
        alert.informativeText = "Actívalo en Ajustes del Sistema › Privacidad y seguridad › Grabación de pantalla y audio del sistema. Después vuelve a abrir Nitidel."
        alert.addButton(withTitle: "Abrir Ajustes")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn { openPrivacy() }
        return false
    }

    private func fail(_ error: Error) {
        Toast.show("Error al capturar: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill", duration: 3)
    }

    func startOverlay(_ mode: CaptureMode) {
        guard OverlayController.current == nil, ensurePermission() else { return }
        let wins = WindowList.onScreen()
        Task { @MainActor in
            do {
                let shots = try await Capturer.captureScreens()
                // Dos pulsaciones rápidas lanzan dos capturas: solo la primera puede mostrar la capa.
                guard OverlayController.current == nil else { return }
                OverlayController(shots: shots, windows: wins, mode: mode) { [weak self] r in self?.handle(r, mode: mode) }.show()
            } catch { fail(error) }
        }
    }

    private func handle(_ result: OverlayResult, mode: CaptureMode) {
        switch result {
        case .cancel:
            break
        case .color(let hex):
            Clipboard.copy(hex)
            Toast.show("Color \(hex) copiado", symbol: "eyedropper.full")
        case let .area(img, scale, screen, rect, windowID, dragged):
            if dragged && mode != .scroll { Prefs.lastArea = (displayID(of: screen), rect) }
            if mode != .scroll { playCaptureSound() }
            switch mode {
            case .scroll:
                ScrollCaptureController.start(screen: screen, rect: rect)
            case .edit:
                if let id = windowID {
                    Task { @MainActor in
                        if let (w, s) = try? await Capturer.captureWindow(id: id) {
                            EditorController.open(image: w, scale: s, backdrop: Prefs.windowBackdrop)
                        } else {
                            EditorController.open(image: img, scale: scale)
                        }
                    }
                } else {
                    EditorController.open(image: img, scale: scale)
                }
            case .ocr:
                OCR.copyText(from: img)
            case .pin:
                let global = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
                PinPanel.show(image: img, scale: scale, frame: global)
            case .color:
                break
            }
        }
    }

    func captureFullscreen() {
        guard ensurePermission() else { return }
        let screen = screenUnderMouse()
        Task { @MainActor in
            do {
                guard let shot = try await Capturer.captureScreens(only: screen).first else { return }
                playCaptureSound()
                EditorController.open(image: shot.image, scale: shot.scale)
            } catch { fail(error) }
        }
    }

    func captureActiveWindow() {
        guard ensurePermission() else { return }
        guard let w = WindowList.frontmost() else { Toast.show("No hay ninguna ventana activa", symbol: "macwindow"); return }
        Task { @MainActor in
            do {
                let (img, scale) = try await Capturer.captureWindow(id: w.id)
                playCaptureSound()
                EditorController.open(image: img, scale: scale, backdrop: Prefs.windowBackdrop)
            } catch { fail(error) }
        }
    }

    func repeatLastArea() {
        guard ensurePermission() else { return }
        guard let last = Prefs.lastArea, let screen = NSScreen.screens.first(where: { displayID(of: $0) == last.display }) else {
            startOverlay(.edit)
            return
        }
        Task { @MainActor in
            do {
                guard let shot = try await Capturer.captureScreens(only: screen).first else { return }
                let sx = CGFloat(shot.image.width) / screen.frame.width, sy = CGFloat(shot.image.height) / screen.frame.height
                let r = last.rect
                let px = CGRect(x: r.minX * sx, y: (screen.frame.height - r.maxY) * sy, width: r.width * sx, height: r.height * sy).integral
                guard let img = shot.image.cropping(to: px) else { return }
                playCaptureSound()
                EditorController.open(image: img, scale: shot.scale)
            } catch { fail(error) }
        }
    }

    func delayedCapture() {
        guard ensurePermission() else { return }
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)) {
                Toast.show("Captura en \(3 - i)…", symbol: "timer", duration: 0.9)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.1) { [weak self] in self?.captureFullscreen() }
    }
}
