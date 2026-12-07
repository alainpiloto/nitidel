import AppKit
import Vision

/// Generador determinista (SplitMix64): una semilla fija reproduce cualquier fallo.
struct TestRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Un test de propiedad por cada bug corregido en el historial. Se ejecuta dentro de `--selftest`.
@MainActor
final class BugPropertyTests {
    // Vision puede reconocer la cadena y devolver una caja de caracteres vacía.
    private final class EmptyBox: VNRecognizedText {
        var content = ""
        var fails = false
        override var string: String { content }
        override func __boundingBox(for range: NSRange, error: NSErrorPointer) -> VNRectangleObservation {
            if fails { error?.pointee = NSError(domain: "test", code: 1) }
            return VNRectangleObservation(boundingBox: fails ? CGRect(x: 0.95, y: 0.99, width: 0.01, height: 0.001) : .zero)
        }
    }
    private final class FrameStorage {
        let data: NSData
        init(_ bytes: [UInt8]) { data = Data(bytes) as NSData }
    }

    private static let seed: UInt64 = 0xB06F17

    static func run() -> Bool {
        let suite = BugPropertyTests()
        suite.recognition()
        for _ in 0..<16 { suite.captureAndEdit() }
        suite.shortcutsAndCache()
        return suite.failures.isEmpty
    }

    private var rng = TestRNG(seed: seed)
    private var failures = Set<String>()

    private func check(_ name: String, _ input: @autoclosure () -> String, _ ok: Bool) {
        if !ok && failures.insert(name).inserted {
            print("FALLO: \(name), semilla \(Self.seed), entrada \(input())")
        }
    }

    private func number(_ range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &rng)
    }

    private func matches(_ s: String) -> [NSRange] {
        let range = NSRange(s.startIndex..., in: s)
        return OCR.sensitivePatterns.flatMap { $0.matches(in: s, range: range).map(\.range) }
    }

    private func recognition() {
        for _ in 0..<128 {
            let atom = String((0..<number(1...8)).map { _ in "!#$%&'*+/=?^_`{|}~-".randomElement(using: &rng)! })
            let mail = "a\(atom)b\(number(0...999))@example.org"
            check("correo completo", mail, matches(mail).contains(NSRange(mail.startIndex..., in: mail)))
            let year = number(2000...2099), month = number(1...12), day = number(1...28)
            let hour = number(0...23), minute = number(0...59)
            let date = [String(format: "%04d-%02d-%02d %02d:%02d", year, month, day, hour, minute),
                        String(format: "%04d-%02d-%02d %02d.%02d.%02d", year, month, day, hour, minute, minute),
                        String(format: "%02d.%02d.%04d %02d:%02d", day, month, year, hour, minute),
                        String(format: "%02d-%02d-%04d %02d.%02d", day, month, year, hour, minute),
                        String(format: "%02d.%02d.%04d", day, month, year)].randomElement(using: &rng)!
            check("fecha", date, matches(date).isEmpty)
            let amount = "\(number(1...999))" + (0..<number(2...3)).map { _ in String(format: ".%03d", number(0...999)) }.joined()
                + (Bool.random(using: &rng) ? String(format: ",%02d €", number(0...99)) : " €")
            check("importe", amount, matches(amount).isEmpty)
            let word = ["sk", "pk", "rk", "ghp", "gho"].randomElement(using: &rng)! + String((0..<number(8...14)).map { _ in "abdeinorst".randomElement(using: &rng)! })
            check("palabra corriente", word, matches(word).isEmpty)
            let digits = String(format: "%03d %03d %03d", number(100...999), number(100...999), number(100...999))
            let phone = "+34 " + digits
            check("teléfono", phone, matches(phone).contains(NSRange(phone.startIndex..., in: phone)))
            let us = "(\(number(200...999))) " + digits.prefix(3) + "-" + digits.suffix(3) + "\(number(0...9))"
            check("teléfono con paréntesis", us, matches(us).contains(NSRange(location: 1, length: us.count - 1)))
            let defaultLaunch = day.isMultiple(of: 2)
            let info: [AnyHashable: Any] = [NSApplication.launchIsDefaultUserInfoKey: defaultLaunch, mail: year]
            let notification = Notification(name: NSApplication.didFinishLaunchingNotification, userInfo: info)
            check("aviso de arranque", "\(defaultLaunch), \(mail)", AppDelegate.launchedSilently(notification) == !defaultLaunch)
            let prefix = ["sk-", "sk_", "pk_", "rk_", "sk.", "ghp_", "gho_", "ghs_", "github_pat", "xoxa", "xoxb", "xoxp", "xoxr", "AKIA", "AIza", "eyJ"].randomElement(using: &rng)!
            let token = prefix + String((0..<number(8...24)).map { _ in "abcXYZ0189_-.".randomElement(using: &rng)! })
            check("token", token, matches(token).contains(NSRange(token.startIndex..., in: token)))
            let bban = (0..<number(12...30)).map { _ in "ABCXYZ0123456789".randomElement(using: &rng)! }
            let spaced = Bool.random(using: &rng)
            let iban = "GB\(number(10...99))" + bban.enumerated().map { (spaced && $0.offset % 4 == 0 ? " " : "") + String($0.element) }.joined()
            check("IBAN completo", iban, matches(iban).contains(NSRange(iban.startIndex..., in: iban)))
            let aws = String(((0..<38).map { _ in "abcXYZ0189/+".randomElement(using: &rng)! } + ["/", "7"]).shuffled(using: &rng))
            check("clave base64", aws, matches(aws).contains(NSRange(location: 0, length: 40)))
            let ip = (0..<4).map { _ in String(number(0...255)) }.joined(separator: ".")
            check("dirección IP", ip, matches(ip).contains(NSRange(ip.startIndex..., in: ip)))

            let tile = CGRect(x: number(0...500), y: number(1000...30000), width: number(512...3000), height: number(201...1200))
            let rect = CGRect(x: tile.minX + 30, y: tile.minY + CGFloat(number(0...100)), width: CGFloat(number(20...400)), height: CGFloat(number(10...60)))
            let box = CGRect(x: (rect.minX - tile.minX) / tile.width, y: (tile.maxY - rect.maxY) / tile.height,
                             width: rect.width / tile.width, height: rect.height / tile.height)
            let candidate = EmptyBox()
            candidate.content = mail
            candidate.fails = Bool.random(using: &rng)
            let line = TextLine(candidate: candidate, tile: tile, rect: rect)
            check("caja OCR vacía", "\(mail), \(rect)", OCR.sensitiveRects([line]).contains { $0.contains(rect) })
            let decoded = TextLine.pixelRect(box, in: tile)
            check("coordenadas OCR", "\(rect) en \(tile)", abs(decoded.minX - rect.minX) < 0.001 && abs(decoded.minY - rect.minY) < 0.001
                  && abs(decoded.width - rect.width) < 0.001 && abs(decoded.height - rect.height) < 0.001)
        }

        check("aviso de arranque", "sin userInfo", !AppDelegate.launchedSilently(Notification(name: NSApplication.didFinishLaunchingNotification)))

        for lower in [3500, 12500] {
            let w = number(1700...1900), h = number(lower...(lower + 900))
            check("franjas OCR", "\(w)×\(h)", SelfTest.tallOCRTest(width: w, height: h))
        }
    }

    private func shortcutsAndCache() {
        _ = NSApplication.shared
        let base = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let editor = EditorController(image: base, scale: 1, backdrop: false)
        let starts = (0..<3).map { CGPoint(x: 10 + $0 * 20, y: 10) }
        // ⌘[ / ⌘] van por tecla física: el carácter cambia con la distribución del teclado.
        for _ in 0..<32 {
            editor.doc.annotations = starts.map { Annotation(tool: .rect, points: [$0, CGPoint(x: $0.x + 9, y: 30)], color: .black, width: 1) }
            editor.select(tool: .select)
            editor.canvas.selected = 1
            let front = Bool.random(using: &rng), option = Bool.random(using: &rng)
            let ch = String("+`´ç¡'][".randomElement(using: &rng)!)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: option ? [.command, .option] : [.command], timestamp: 0,
                                         windowNumber: 0, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false,
                                         keyCode: front ? 30 : 33)!
            let handled = editor.window.performKeyEquivalent(with: event)
            let expected = front ? [starts[0], starts[2], starts[1]] : [starts[1], starts[0], starts[2]]
            check("atajo de capas", "\(ch), frente \(front), ⌥ \(option)", handled && editor.doc.annotations.map(\.start) == expected)
        }
        // Teclado con el botón pulsado: no cambia nada y soltar después no falla.
        for _ in 0..<64 {
            editor.doc.annotations = starts.map { Annotation(tool: .rect, points: [$0, CGPoint(x: $0.x + 9, y: 30)], color: .black, width: 1) }
            editor.select(tool: .select)
            editor.canvas.selected = 1
            func mouse(_ type: NSEvent.EventType, _ p: CGPoint, shift: Bool = false) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: editor.canvas.convert(editor.canvas.toView(p), to: nil), modifierFlags: shift ? [.shift] : [],
                                   timestamp: 0, windowNumber: editor.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let press = number(0...2)   // tirador, cuerpo de la anotación, fondo con Mayús
            let at = [CGPoint(x: starts[1].x + 9, y: 30), CGPoint(x: starts[1].x + 4, y: 20), CGPoint(x: 150, y: 150)][press]
            editor.canvas.mouseDown(with: mouse(.leftMouseDown, at, shift: press == 2))
            let key = number(0...6)
            if key == 6 {
                editor.canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                             characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)!)
            } else {
                let ch = ["x", "z", "d", "v", "a", "]"][key]
                _ = editor.window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                    windowNumber: 0, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: key == 5 ? 30 : 0)!)
            }
            check("teclado durante el arrastre", "pulsación \(press), tecla \(key)", editor.doc.annotations.map(\.start) == starts)
            let to = CGPoint(x: number(0...199), y: number(0...199))
            editor.canvas.mouseDragged(with: mouse(.leftMouseDragged, to, shift: press == 2))
            editor.canvas.mouseUp(with: mouse(.leftMouseUp, to))
            check("soltar tras el teclado", "pulsación \(press), tecla \(key), hasta \(to)", editor.doc.annotations.count == 3 && !editor.canvas.dragging)
        }
        // Mayús al seleccionar el área de captura: el cuadrado no se sale de la pantalla.
        if let screen = NSScreen.screens.first {
            let overlay = OverlayController(shots: [], windows: [], mode: .edit) { _ in }
            let view = OverlayView(frame: CGRect(x: 0, y: 0, width: 300, height: 200), shot: ScreenShot(screen: screen, image: base, scale: 1), controller: overlay)
            for _ in 0..<64 {
                let from = CGPoint(x: number(0...300), y: number(0...200)), to = CGPoint(x: number(-100...400), y: number(-100...300))
                for (type, p) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to)] {
                    let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [.shift], timestamp: 0, windowNumber: 0, context: nil,
                                                   eventNumber: 0, clickCount: 1, pressure: 1)!
                    if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseDragged(with: event) }
                }
                check("área con Mayús", "\(from) → \(to)", view.selection.map { $0.minX >= 0 && $0.minY >= 0 && $0.maxX <= 300 && $0.maxY <= 200 } == true)
            }
            withExtendedLifetime(overlay) {}
        }
        let doc = EditorDocument(image: base, scale: 1)
        let r = CGRect(x: number(0...50), y: number(0...50), width: number(20...100), height: number(20...100))
        check("caché de desenfoque", "\(r)", Renderer.heavyBlur(doc, r).map { $0 === Renderer.heavyBlur(doc, r) } == true)
        for i in 0..<70 { _ = Renderer.heavyBlur(doc, CGRect(x: i, y: 0, width: 8, height: 8)) }
        check("caché de desenfoque acotada", "70 zonas", doc.blurCache.count <= 65)
    }

    private func captureAndEdit() {
        let width = number(96...128), height = number(128...160)
        let offsets = [0, 0, number(2...8) * 2 + 1, number(36...55), number(75...100)]
        // Cada fila tiene textura propia; el pie fijo contrasta con toda la página.
        let rows = (0..<(height + offsets.last!)).map { _ in UInt8(number(25...210)) }
        let footer = number(4...10)
        weak var previousStorage: FrameStorage?
        func frame(_ offset: Int, observe: Bool = false) -> CGImage {
            var bytes = [UInt8]()
            for y in 0..<height {
                let shade: UInt8 = y < 4 ? 0 : (y >= height - footer ? 255 : rows[y + offset])
                bytes.append(contentsOf: repeatElement(shade, count: width))
            }
            let storage = FrameStorage(bytes)
            if observe { previousStorage = storage }
            let provider = CGDataProvider(dataInfo: Unmanaged.passRetained(storage).toOpaque(),
                                          data: storage.data.bytes, size: storage.data.length) { info, _, _ in
                if let info { Unmanaged<FrameStorage>.fromOpaque(info).release() }
            }!
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                           space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
                           decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let lifetime = autoreleasepool { () -> ScrollStitcher in
            let previous = frame(0, observe: true)
            let st = ScrollStitcher(first: previous)
            _ = st.add(frame(offsets[2]))
            return st
        }
        withExtendedLifetime(lifetime) {
            check("liberar fotograma", "\(width)×\(height), salto \(offsets[2])", previousStorage == nil)
        }
        let first = frame(0)
        // La barra del navegador puede cambiar incluso cuando el contenido no se mueve.
        let sidebar = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        sidebar.draw(first, in: CGRect(x: 0, y: 0, width: width, height: height))
        sidebar.setFillColor(gray: 0, alpha: 1)
        sidebar.fill(CGRect(x: width * 62 / 64, y: 0, width: width, height: height))
        check("barra lateral", "\(width)×\(height)", ScrollStitcher(first: first).add(sidebar.makeImage()!) == .same)
        thumbnail(first)
        stitching(first: first, offsets: offsets, rows: rows, footer: footer, frame: { frame($0) })
        editing(first)
    }

    private func thumbnail(_ first: CGImage) {
        let width = first.width, height = first.height
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let thumbnailOK: Bool = {
            guard ImageFile.write(first, scale: 1, to: url), let before = Thumbnail.image(for: url),
                  let part = first.cropping(to: CGRect(x: 0, y: 0, width: width / 2, height: height)),
                  ImageFile.write(part, scale: 1, to: url) else { return false }
            do {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
                                                      ofItemAtPath: url.path)
            } catch { return false }
            // El menú reconstruye las URL de Recientes en cada apertura.
            guard let after = Thumbnail.image(for: URL(fileURLWithPath: url.path)) else { return false }
            return after.size.width < before.size.width * 0.6
        }()
        check("miniatura actualizada", "\(width)×\(height)", thumbnailOK)
    }

    private func stitching(first: CGImage, offsets: [Int], rows: [UInt8], footer: Int, frame: (Int) -> CGImage) {
        let width = first.width, height = first.height
        let stitcher = ScrollStitcher(first: first)
        for (a, b) in zip(offsets, offsets.dropFirst()) {
            check("paso de scroll", "\(width)×\(height) \(offsets) \(a)→\(b)", stitcher.add(frame(b)) == (a == b ? .same : .moved(b - a)))
        }
        let total = height + offsets.last!
        let output = stitcher.image()
        check("alto unido", "\(height) \(offsets)", output?.height == total)
        if let output, output.height == total {
            let sig = ScrollStitcher.signature(output, columns: 1)
            let expected = ScrollStitcher.signature(first, columns: 1)
            check("filas sin mezclar", "\(width)×\(height)", Array(expected[4..<(height - footer)]) == Array(rows[4..<(height - footer)]))
            check("contenido unido", "\(width)×\(height) pie \(footer) \(offsets)", (0..<total).allSatisfy {
                let value: UInt8 = $0 < 4 ? 0 : ($0 >= total - footer ? 255 : rows[$0])
                return abs(Int(sig[$0]) - Int(value)) <= 2
            })
        }
    }

    private func editing(_ first: CGImage) {
        let width = first.width, height = first.height
        let dpi = number(76...105)
        let size = CGSize(width: CGFloat(width) * 72 / CGFloat(dpi), height: CGFloat(height) * 72 / CGFloat(dpi))
        let nsImage = NSImage(cgImage: first, size: size)
        let loaded = nsImage.cgImageWithScale()
        check("escala de imagen", "\(width)×\(height) a \(dpi) ppp", loaded.map { $0.1 == max(1, (CGFloat($0.0.width) / size.width).rounded()) } == true)

        let scale = CGFloat(number(1...3))
        let doc = EditorDocument(image: first, scale: scale)
        let button = FlatButton(icon: "doc", label: nil, target: nil, action: nil)
        let foreign = NSTrackingArea(rect: CGRect(x: 0, y: 0, width: width, height: height),
                                     options: [.mouseEnteredAndExited, .activeAlways], owner: button, userInfo: nil)
        button.addTrackingArea(foreign)
        for _ in 0..<(dpi % 7 + 1) { button.updateTrackingAreas() }
        check("área del tooltip", "\(width)×\(height), \(dpi)", button.trackingAreas.contains { $0 === foreign } && button.trackingAreas.count == 2)
        let font = NSFont.safeMonospaced(ofSize: CGFloat(dpi) / 4, weight: .medium)
        let glyphs = NSAttributedString(string: "#ABCDEF \(dpi)", attributes: [.font: font]).size()
        check("fuente", "\(dpi) / 4", glyphs.width > 0 && glyphs.height > 0 && font.pointSize == CGFloat(dpi) / 4
              && NSAttributedString(string: "iiii", attributes: [.font: font]).size().width == NSAttributedString(string: "WWWW", attributes: [.font: font]).size().width)
        let mask = CGRect(x: 10, y: 12, width: width - 30, height: height - 40)
        doc.backdrop.enabled = false
        let plain = Renderer.export(doc).map { img in
            (Int(mask.minY)..<Int(mask.maxY)).compactMap { pixelColor(img, x: Int(mask.midX), y: $0)?.redComponent }
        } ?? []
        for opaque in [true, false] {
            doc.annotations = [Annotation(tool: .blur, points: [mask.origin, CGPoint(x: mask.maxX, y: mask.maxY)],
                                          color: .black, width: 1, opaque: opaque)]
            doc.backdrop.enabled = dpi.isMultiple(of: 2)
            let inset = doc.backdrop.enabled ? Int(Renderer.padding(for: doc.crop)) : 0
            let samples = Renderer.export(doc).map { img in
                (0..<12).compactMap { k in pixelColor(img, x: inset + Int(mask.midX), y: inset + Int(mask.midY) + k)?.redComponent }
            } ?? []
            let spread = (samples.max() ?? 1) - (samples.min() ?? 0)
            check(opaque ? "tapa opaca" : "desenfoque", "\(width)×\(height), fondo \(doc.backdrop.enabled)",
                  samples.count == 12 && (opaque ? samples.allSatisfy { abs($0 - 28 / 255) < 0.01 }
                      : spread < 0.08 && samples.min()! > (plain.min() ?? 1) - 0.02 && samples.max()! < (plain.max() ?? 0) + 0.02))
        }
        let canvas = CanvasView(doc: doc)
        let origin = CGPoint(x: number(1...20), y: number(1...20))
        let end = CGPoint(x: number(50...75), y: number(60...95))
        let rect = Annotation(tool: .rect, points: [origin, end], color: .black, width: 2)
        let p = CGPoint(x: end.x + CGFloat(number(10...30)), y: end.y + CGFloat(number(10...30)))
        let input = "\(origin), \(end), \(p)"
        let corner = [0, 2, 4, 6].randomElement(using: &rng)!
        let anchor = CGPoint(x: [0, 6].contains(corner) ? end.x : origin.x, y: [0, 2].contains(corner) ? end.y : origin.y)
        let q = CGPoint(x: number(0...150), y: number(0...150))
        check("esquina", "\(input), tirador \(corner) a \(q)", {
            let f = rect.resized(.box(corner), to: q, constrain: false).frame, g = CGRect.from(anchor, q)
            return abs(f.minX - g.minX) < 0.001 && abs(f.minY - g.minY) < 0.001 && abs(f.width - g.width) < 0.001 && abs(f.height - g.height) < 0.001
        }())
        let left = rect.resized(.box(7), to: CGPoint(x: 0, y: p.y), constrain: false)
        check("lado", input, abs(left.start.x) < 0.001 && left.start.y == origin.y && left.end == end)
        let prop = rect.resized(.box(4), to: p, constrain: true).frame
        check("proporción", input, abs(prop.width / prop.height - rect.frame.width / rect.frame.height) < 0.001 && prop.origin == origin
              && (abs(prop.maxX - p.x) < 0.001 || abs(prop.maxY - p.y) < 0.001) && prop.maxX >= p.x - 0.001 && prop.maxY >= p.y - 0.001)
        // Una caja plana (dibujada en vertical u horizontal) también se puede ensanchar.
        var flat = rect
        flat.points[1].x = origin.x
        let wide = flat.resized(.box([3, 4].randomElement(using: &rng)!), to: CGPoint(x: p.x, y: end.y), constrain: false).frame
        check("caja plana", input, wide.minX == origin.x && wide.maxX == p.x && wide.height == rect.frame.height)
        flat = rect
        flat.points[1].y = origin.y
        let tall = flat.resized(.box(5), to: p, constrain: false).frame
        check("caja plana en alto", input, tall.minY == origin.y && tall.maxY == p.y && tall.width == rect.frame.width)
        var free = rect
        free.tool = .freehand
        free.points.insert(CGPoint(x: origin.x + 3, y: origin.y + 6), at: 1)
        let stretched = free.resized(.box(3), to: CGPoint(x: end.x + rect.frame.width, y: 0), constrain: false)
        check("trazo", input, stretched.points == free.points.map { CGPoint(x: origin.x + 2 * ($0.x - origin.x), y: $0.y) })
        var arrow = rect
        arrow.tool = .arrow
        check("extremo", input, arrow.resized(.endpoint(1), to: p, constrain: false).points == [origin, p])
        var flipped = free
        flipped.flip(horizontal: true)
        check("reflejo", input, flipped.points == free.points.map { CGPoint(x: origin.x + end.x - $0.x, y: $0.y) })
        flipped.flip(horizontal: true)
        check("doble reflejo", input, flipped.points == free.points)
        var rotated = free
        rotated.rotate90()
        let center = CGPoint(x: rect.frame.midX, y: rect.frame.midY)
        check("giro", input, rotated.points == free.points.map { CGPoint(x: center.x + center.y - $0.y, y: center.y + $0.x - center.x) })
        for _ in 0..<3 { rotated.rotate90() }
        check("cuatro giros", input, rotated.points == free.points)

        let text = Annotation(tool: .text, points: [origin], color: .black, width: 1, text: "Revisión \(dpi)", fontSize: CGFloat(dpi / 4))
        for tool in [Tool.text, .counter] {
            var label = text
            label.tool = tool
            let f = label.frame
            let target = tool == .text ? CGPoint(x: f.maxX + f.width, y: f.maxY) : CGPoint(x: f.minX - f.width, y: f.minY)
            let scaled = label.resized(.box(tool == .text ? 4 : 0), to: target, constrain: false)
            check(tool == .text ? "escalar texto" : "escalar contador", "\(input), \(label.fontSize)", scaled.fontSize == label.fontSize * 2 && (tool == .text ? scaled.start == origin : abs(scaled.frame.maxX - f.maxX) < 1))
        }
        // Confirmar un texto sin cambiarlo no deja un paso de deshacer vacío.
        doc.annotations = [text]
        canvas.beginText(at: origin, editing: 0)
        canvas.commitText()
        check("texto intacto", text.text, !doc.undo() && doc.annotations.first?.text == text.text)

        layers(doc: doc, canvas: canvas, rect: rect)
    }

    private func layers(doc: EditorDocument, canvas: CanvasView, rect: Annotation) {
        let scale = doc.scale
        let count = number(3...8)
        let originals = (0..<count).map { i in
            var a = rect
            a.move(by: CGVector(dx: i * 2, dy: i))
            return a
        }
        doc.annotations = originals
        let starts = originals.map(\.start)
        canvas.tool = .select
        canvas.selectAll()
        check("seleccionar todo", "\(count)", canvas.selection == IndexSet(0..<count) && canvas.selected == nil)
        let i = number(0...(count - 2))
        canvas.selected = i
        let shift = 12 * scale
        let copied = CGPoint(x: starts[i].x + shift, y: starts[i].y + shift)
        canvas.duplicateSelection()
        check("duplicar", "\(count), \(i), \(scale)", doc.annotations.map(\.start) == starts + [copied] && canvas.selected == count)
        canvas.reorderSelection(-2)
        check("al fondo", "\(count), \(i)", doc.annotations.map(\.start) == [copied] + starts && canvas.selected == 0)
        canvas.reorderSelection(1)
        check("adelantar", "\(count), \(i)", doc.annotations.map(\.start) == [starts[0], copied] + starts.dropFirst() && canvas.selected == 1)
        for _ in 0..<3 { _ = doc.undo() }
        check("deshacer capas", "\(count), \(i)", doc.annotations.map(\.start) == starts && !doc.undo())
        canvas.selectAll()
        _ = canvas.copySelection()
        for n in 1...2 {
            canvas.paste()
            let expected = starts.map { CGPoint(x: $0.x + CGFloat(n) * shift, y: $0.y + CGFloat(n) * shift) }
            check("pegado \(n)", "\(count), \(scale)", doc.annotations.suffix(count).map(\.start) == expected && canvas.selection == IndexSet((n * count)..<((n + 1) * count)))
        }
        canvas.selection = [i, count - 1]
        let before = doc.annotations.map(\.start)
        canvas.cutSelection()
        let kept = before.enumerated().filter { $0.offset != i && $0.offset != count - 1 }.map(\.element)
        check("cortar", "\(count), \(i)", doc.annotations.map(\.start) == kept && canvas.selection.isEmpty)
        canvas.paste()
        check("pegar corte", "\(count), \(i)", doc.annotations.map(\.start) == kept + [starts[i], starts[count - 1]])
        canvas.deleteSelection()
        check("eliminar grupo", "\(count), \(i)", doc.annotations.map(\.start) == kept)
        for _ in 0..<5 { _ = doc.undo() }
        check("deshacer grupo", "\(count), \(i)", doc.annotations.map(\.start) == starts && !doc.undo())
    }
}
