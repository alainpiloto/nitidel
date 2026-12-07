import AppKit

/// Invariantes implícitos del código, comprobados de forma exhaustiva o aleatoria. Se ejecuta dentro de `--selftest`.
/// Cada comprobación lleva su nivel: EXHAUSTIVA (todo el dominio, o hasta la cota indicada) o ALEATORIA
/// (semilla fija y número de casos indicados; es evidencia, no demostración). El informe con las pruebas
/// escritas y los contraejemplos está fuera del repositorio.
@MainActor
enum InvariantTests {
    static func run() -> Bool {
        _ = NSApplication.shared
        var ok = true
        let checks: [(String, () -> Bool)] = [
            ("deshacer/rehacer", undoRedoExhaustive),
            ("tope de deshacer", undoCap),
            ("índices de la selección", selectionFuzz),
            ("geometría de anotaciones", geometryFuzz),
            ("lienzo toImage/toView", canvasRoundTrip),
            ("tamaño exportado", exportSize),
            ("color hexadecimal", hexRoundTrip),
            ("unión con desplazamiento", stitchFuzz),
            ("unión con fotogramas mínimos", stitchTiny),
            ("patrón de teléfono", phonePattern),
        ]
        for (name, check) in checks {
            let t = Date()
            let passed = check()
            print("Invariante \(name): \(passed ? "ok" : "FALLA") (\(Int(Date().timeIntervalSince(t) * 1000)) ms)")
            if !passed { ok = false }
        }
        return ok
    }

    private static func fallo(_ s: String) -> Bool { print("FALLO: \(s)"); return false }

    private static func blank(_ w: Int, _ h: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    // MARK: - EditorDocument

    /// EXHAUSTIVA: todas las secuencias de hasta 8 operaciones {editar, deshacer, rehacer} se comparan con un
    /// modelo de referencia de dos pilas (3^0 + … + 3^8 = 9841 secuencias).
    static func undoRedoExhaustive() -> Bool {
        let base = blank(4, 4)
        func apply(_ doc: EditorDocument, _ k: Int) {
            doc.annotations = [Annotation(tool: .rect, points: [.zero, CGPoint(x: k, y: k)], color: .red, width: CGFloat(k))]
            doc.crop = CGRect(x: 0, y: 0, width: k, height: 1)
            doc.backdrop.preset = k
        }
        func key(_ doc: EditorDocument) -> [CGFloat] {
            doc.annotations.map(\.width) + [doc.crop.width, CGFloat(doc.backdrop.preset)]
        }
        for n in 0...8 {
            var total = 1
            for _ in 0..<n { total *= 3 }
            for code in 0..<total {
                let doc = EditorDocument(image: base, scale: 1)
                var past: [[CGFloat]] = [], future: [[CGFloat]] = []
                var present = key(doc)
                var c = code, edits = 0
                for _ in 0..<n {
                    let op = c % 3
                    c /= 3
                    switch op {
                    case 0:
                        edits += 1
                        doc.checkpoint()
                        apply(doc, edits)
                        past.append(present); future = []; present = key(doc)
                    case 1:
                        let r = doc.undo()
                        if r != !past.isEmpty { return fallo("deshacer devolvió \(r), secuencia \(code) de \(n)") }
                        if r { future.append(present); present = past.removeLast() }
                    default:
                        let r = doc.redo()
                        if r != !future.isEmpty { return fallo("rehacer devolvió \(r), secuencia \(code) de \(n)") }
                        if r { past.append(present); present = future.removeLast() }
                    }
                    if key(doc) != present { return fallo("estado \(key(doc)) ≠ \(present), secuencia \(code) de \(n)") }
                }
            }
        }
        return true
    }

    /// Un caso (n = 250 ediciones; la cota general está demostrada a mano): se pueden deshacer exactamente las 200 últimas.
    static func undoCap() -> Bool {
        let doc = EditorDocument(image: blank(4, 4), scale: 1)
        for k in 1...250 { doc.checkpoint(); doc.backdrop.preset = k }
        var undos = 0
        while doc.undo() { undos += 1 }
        if undos != 200 || doc.backdrop.preset != 50 { return fallo("tope: \(undos) deshacer, estado \(doc.backdrop.preset)") }
        return true
    }

    // MARK: - Selección del lienzo

    /// ALEATORIA (semilla 0x5E1EC7, 6000 operaciones): tras cada acción atómica del lienzo todos los índices
    /// de `selection` están dentro de `annotations`. Deshacer/rehacer replican EditorController.undo/redo
    /// (vacían la selección). No cubre acciones intercaladas con un arrastre: ver el informe.
    static func selectionFuzz() -> Bool {
        var rng = TestRNG(seed: 0x5E1EC7)
        let doc = EditorDocument(image: blank(400, 300), scale: 1)
        let canvas = CanvasView(doc: doc)
        canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        canvas.tool = .select
        let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
        let shiftTab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0, windowNumber: 0, context: nil,
                                        characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
        var log: [Int] = []
        for step in 0..<6000 {
            let n = doc.annotations.count
            let op = Int.random(in: 0..<16, using: &rng)
            log.append(op)
            switch op {
            case 0, 1:
                doc.checkpoint()
                let p = CGPoint(x: .random(in: 0...400, using: &rng), y: .random(in: 0...300, using: &rng))
                doc.annotations.append(Annotation(tool: .rect, points: [p, CGPoint(x: p.x + 20, y: p.y + 20)], color: .red, width: 2))
            case 2: canvas.selectAll()
            case 3: if n > 0 { canvas.selected = Int.random(in: 0..<n, using: &rng) }
            case 4: if n > 0 { canvas.selection.insert(Int.random(in: 0..<n, using: &rng)) }
            case 5: canvas.deleteSelection()
            case 6: canvas.cutSelection()
            case 7: canvas.copySelection()
            case 8: canvas.paste()
            case 9: canvas.duplicateSelection()
            case 10: canvas.reorderSelection([2, 1, -1, -2][Int.random(in: 0..<4, using: &rng)])
            case 11: canvas.transformSelection(Int.random(in: 0..<3, using: &rng))
            case 12: if doc.undo() { canvas.selection = [] }
            case 13: if doc.redo() { canvas.selection = [] }
            case 14: canvas.keyDown(with: Bool.random(using: &rng) ? tab : shiftTab)
            default: canvas.selection = []
            }
            if let bad = canvas.selection.first(where: { $0 >= doc.annotations.count }) {
                return fallo("semilla 0x5E1EC7, paso \(step): índice \(bad) con \(doc.annotations.count) anotaciones; últimas operaciones \(log.suffix(8))")
            }
        }
        return true
    }

    // MARK: - Geometría

    /// ALEATORIA (semilla 0x6E0, 3000 anotaciones): marco normalizado, voltear dos veces y girar cuatro veces
    /// devuelven los puntos, voltear conserva el marco, y en `resized` el tirador arrastrado acaba bajo el puntero.
    static func geometryFuzz() -> Bool {
        var rng = TestRNG(seed: 0x6E0)
        let tools: [Tool] = [.arrow, .rect, .oval, .line, .highlighter, .freehand, .blur, .spotlight]
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 1e-6 * max(1, abs(a), abs(b)) }
        func nearP(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { near($0.x, $1.x) && near($0.y, $1.y) }
        }
        func coord() -> CGFloat { .random(in: -1000...5000, using: &rng) }
        for i in 0..<3000 {
            let tool = tools[Int.random(in: 0..<tools.count, using: &rng)]
            let count = tool == .freehand ? Int.random(in: 3...10, using: &rng) : 2
            let a = Annotation(tool: tool, points: (0..<count).map { _ in CGPoint(x: coord(), y: coord()) }, color: .red, width: 4)
            let f = a.frame
            let where_ = "semilla 0x6E0, caso \(i), \(tool), puntos \(a.points)"
            if f.width < 0 || f.height < 0 { return fallo("marco sin normalizar, \(where_)") }
            for h in [true, false] {
                var b = a
                b.flip(horizontal: h)
                if !(near(b.frame.minX, f.minX) && near(b.frame.maxX, f.maxX) && near(b.frame.minY, f.minY) && near(b.frame.maxY, f.maxY)) {
                    return fallo("voltear cambia el marco, \(where_)")
                }
                b.flip(horizontal: h)
                if !nearP(b.points, a.points) { return fallo("voltear dos veces no es la identidad, \(where_)") }
            }
            var r = a
            r.rotate90()
            if !(near(r.frame.midX, f.midX) && near(r.frame.midY, f.midY) && near(r.frame.width, f.height) && near(r.frame.height, f.width)) {
                return fallo("girar 90° no conserva el centro o no intercambia ancho y alto, \(where_)")
            }
            r.rotate90(); r.rotate90(); r.rotate90()
            if !nearP(r.points, a.points) { return fallo("girar cuatro veces no es la identidad, \(where_)") }

            let p = CGPoint(x: coord(), y: coord())
            if a.usesEndpoints {
                for (h, _) in a.handles {
                    guard case .endpoint(let k) = h else { continue }
                    if a.resized(h, to: p, constrain: false).points[k] != p { return fallo("extremo \(k) no sigue al puntero, \(where_)") }
                }
                continue
            }
            guard f.width > 0.5, f.height > 0.5 else { continue }   // por debajo, el eje no se escala (ver informe)
            for (h, _) in a.handles {
                guard case .box(let k) = h else { continue }
                let b = a.resized(h, to: p, constrain: false)
                let movesX = ![1, 5].contains(k), movesY = ![3, 7].contains(k)
                let nb = b.frame
                let xs = [nb.minX, nb.maxX], ys = [nb.minY, nb.maxY]
                if movesX && !xs.contains(where: { near($0, p.x) }) { return fallo("tirador \(k) no llega a x=\(p.x), \(where_)") }
                if movesY && !ys.contains(where: { near($0, p.y) }) { return fallo("tirador \(k) no llega a y=\(p.y), \(where_)") }
                if !movesX && !(near(nb.minX, f.minX) && near(nb.maxX, f.maxX)) { return fallo("tirador \(k) cambia x, \(where_)") }
                if !movesY && !(near(nb.minY, f.minY) && near(nb.maxY, f.maxY)) { return fallo("tirador \(k) cambia y, \(where_)") }
            }
        }
        // Texto y pasos numerados: el tamaño de letra sigue siendo finito y ≥ 4 con cualquier puntero.
        for i in 0..<300 {
            let tool: Tool = Bool.random(using: &rng) ? .text : .counter
            let a = Annotation(tool: tool, points: [CGPoint(x: coord(), y: coord())], color: .red, width: 4,
                               text: "Hola", fontSize: .random(in: 4...200, using: &rng))
            for (h, _) in a.handles {
                let b = a.resized(h, to: CGPoint(x: coord(), y: coord()), constrain: Bool.random(using: &rng))
                if !(b.fontSize.isFinite && b.fontSize >= 4 && b.points[0].x.isFinite && b.points[0].y.isFinite) {
                    return fallo("semilla 0x6E0, caso de texto \(i): tamaño \(b.fontSize), punto \(b.points[0])")
                }
            }
        }
        return true
    }

    /// ALEATORIA (semilla 0xCA4, 2000 puntos en 200 configuraciones): toImage es la inversa de toView,
    /// también con ventanas más pequeñas que los márgenes.
    static func canvasRoundTrip() -> Bool {
        var rng = TestRNG(seed: 0xCA4)
        for cfg in 0..<200 {
            let iw = Int.random(in: 1...3000, using: &rng), ih = Int.random(in: 1...3000, using: &rng)
            let doc = EditorDocument(image: blank(min(iw, 64), min(ih, 64)), scale: CGFloat(Int.random(in: 1...3, using: &rng)))
            doc.backdrop.enabled = Bool.random(using: &rng)
            let canvas = CanvasView(doc: doc)
            canvas.frame = CGRect(x: 0, y: 0, width: .random(in: 0...2500, using: &rng), height: .random(in: 0...1600, using: &rng))
            for _ in 0..<10 {
                let p = CGPoint(x: .random(in: -500...3500, using: &rng), y: .random(in: -500...3500, using: &rng))
                let q = canvas.toImage(canvas.toView(p))
                if abs(q.x - p.x) > 1e-6 * max(1, abs(p.x)) * 1e3 || abs(q.y - p.y) > 1e-6 * max(1, abs(p.y)) * 1e3 {
                    return fallo("semilla 0xCA4, configuración \(cfg): \(p) → \(q), lienzo \(canvas.frame.size)")
                }
            }
        }
        return true
    }

    /// ALEATORIA (semilla 0xE4, 150 recortes enteros): la exportación mide exactamente recorte + 2 × margen,
    /// sin redondeos, con y sin fondo.
    static func exportSize() -> Bool {
        var rng = TestRNG(seed: 0xE4)
        let doc = EditorDocument(image: blank(300, 200), scale: 2)
        for i in 0..<150 {
            let x = Int.random(in: 0...292, using: &rng), y = Int.random(in: 0...192, using: &rng)
            let w = Int.random(in: 8...(300 - x), using: &rng), h = Int.random(in: 8...(200 - y), using: &rng)
            doc.crop = CGRect(x: x, y: y, width: w, height: h)
            doc.backdrop = Backdrop(enabled: Bool.random(using: &rng), preset: Int.random(in: 0..<Backdrop.presets.count, using: &rng))
            let p = doc.backdrop.enabled ? Renderer.padding(for: doc.crop) : 0
            guard p == p.rounded(), let img = Renderer.export(doc) else { return fallo("semilla 0xE4, caso \(i): margen \(p) o exportación nula") }
            if img.width != w + 2 * Int(p) || img.height != h + 2 * Int(p) {
                return fallo("semilla 0xE4, caso \(i): \(img.width)×\(img.height) para recorte \(doc.crop) y margen \(p)")
            }
        }
        return true
    }

    /// EXHAUSTIVA por canal (3 × 256 valores; los canales se leen y escriben por separado) más ALEATORIA
    /// (semilla 0x4E8, 20 000 colores completos) y los colores de la paleta: "#RRGGBB" → NSColor → hexString es la identidad.
    static func hexRoundTrip() -> Bool {
        for shift in [0, 8, 16] {
            for c in 0...255 {
                let s = String(format: "#%06X", c << shift)
                if NSColor(hex: s).hexString != s { return fallo("hex \(s) → \(NSColor(hex: s).hexString)") }
            }
        }
        var rng = TestRNG(seed: 0x4E8)
        for _ in 0..<20_000 {
            let s = String(format: "#%06X", Int.random(in: 0...0xFFFFFF, using: &rng))
            if NSColor(hex: s).hexString != s { return fallo("semilla 0x4E8: hex \(s) → \(NSColor(hex: s).hexString)") }
        }
        for c in Palette.colors where NSColor(hex: c.hexString).hexString != c.hexString { return fallo("paleta \(c.hexString)") }
        return true
    }

    // MARK: - ScrollStitcher

    /// Imagen en escala de grises (sRGB, RGBA) a partir de filas de bytes.
    private static func grayImage(_ w: Int, _ rows: ArraySlice<[UInt8]>) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: w * rows.count * 4)
        for (r, row) in rows.enumerated() {
            for x in 0..<w { let o = (r * w + x) * 4; bytes[o] = row[x]; bytes[o + 1] = row[x]; bytes[o + 2] = row[x] }
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: w, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: cs,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// Canal rojo de cada fila de una imagen.
    private static func redRows(_ img: CGImage) -> [[UInt8]] {
        let w = img.width, h = img.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (0..<h).map { r in (0..<w).map { bytes[(r * w + $0) * 4] } }
    }

    /// ALEATORIA (semilla 0x57C, 120 desplazamientos completos sobre contenido de ruido): cada paso devuelve
    /// `.moved(s)` con el desplazamiento real, el alto final es min(maxHeight, contenido + pie) y la imagen
    /// unida es, fila a fila, la cabecera fija, el contenido recorrido y el pie fijo. Barras fijas de hasta un cuarto del alto.
    static func stitchFuzz() -> Bool {
        var rng = TestRNG(seed: 0x57C)
        for c in 0..<120 {
            let w = [20, 64, 97, 160][c % 4]
            let h = Int.random(in: 60...220, using: &rng)
            let margin = max(4, h / 10)
            let footer = c % 3 == 0 ? Int.random(in: 1...(h / 4), using: &rng) : 0
            let header = c % 4 == 1 ? Int.random(in: 1...(h / 4), using: &rng) : 0
            let limited = c % 5 == 4
            let maxShift = h - max(margin, footer) - max(margin, header) - 24
            var offsets = [0]
            for _ in 0..<Int.random(in: 1...8, using: &rng) { offsets.append(offsets.last! + Int.random(in: 1...maxShift, using: &rng)) }
            let page = (0..<(offsets.last! + h)).map { _ in (0..<w).map { _ in UInt8.random(in: 0...255, using: &rng) } }
            let bar = (0..<footer).map { _ in (0..<w).map { _ in UInt8.random(in: 0...255, using: &rng) } }
            func frame(_ o: Int) -> CGImage { grayImage(w, ArraySlice(Array(page[0..<header]) + Array(page[(o + header)..<(o + h - footer)]) + bar)) }
            let maxHeight = limited ? h + offsets.last! / 2 : 40_000
            let st = ScrollStitcher(first: frame(0), maxHeight: maxHeight)
            let where_ = "semilla 0x57C, caso \(c): \(w)×\(h), cabecera \(header), pie \(footer), desplazamientos \(offsets), maxHeight \(maxHeight)"
            var last = 0
            for o in offsets.dropFirst() {
                let full = st.isFull
                let step = st.add(frame(o))
                if full {
                    if step != .lost { return fallo("añadir con la unión llena devolvió \(step), \(where_)") }
                    continue
                }
                if step != .moved(o - last) { return fallo("paso \(step) en vez de .moved(\(o - last)), \(where_)") }
                last = o
            }
            guard let out = st.image() else { return fallo("sin imagen, \(where_)") }
            let content = Array(page[0..<(last + h - footer)]) + bar
            let expectedH = min(maxHeight, content.count)
            if out.height != expectedH || out.width != w { return fallo("imagen \(out.width)×\(out.height), esperado alto \(expectedH), \(where_)") }
            if redRows(out) != Array(content.prefix(expectedH)) { return fallo("la imagen unida no coincide con el contenido, \(where_)") }
            if !limited && st.contentHeight + footer != out.height { return fallo("contentHeight \(st.contentHeight) + pie ≠ \(out.height), \(where_)") }
        }
        return true
    }

    /// ALEATORIA en contenido, con todos los altos de 1…72 px para anchos {1, 2, 63, 64, 65} y desplazamientos {0, 1, h/4, h/2, h−1}:
    /// fotogramas mínimos no salen de rango (los arrays de Swift abortarían), y si hubo `.moved` la imagen mide
    /// contentHeight + pie, con pie ≥ 0.
    static func stitchTiny() -> Bool {
        var rng = TestRNG(seed: 0x71)
        for w in [1, 2, 63, 64, 65] {
            for h in 1...72 {
                let page = (0..<(2 * h)).map { _ in (0..<w).map { _ in UInt8.random(in: 0...255, using: &rng) } }
                let st = ScrollStitcher(first: grayImage(w, page[0..<h]))
                var moved = false
                for s in [0, 1, h / 4, h / 2, h - 1] where s >= 0 && s + h <= page.count {
                    if case .moved = st.add(grayImage(w, page[s..<(s + h)])) { moved = true }
                }
                guard let out = st.image() else { return fallo("sin imagen para \(w)×\(h)") }
                if !moved && out.height != h { return fallo("sin movimiento, alto \(out.height) ≠ \(h)") }
                if moved && (out.height < st.contentHeight || out.height - st.contentHeight > h / 3) {
                    return fallo("\(w)×\(h): alto \(out.height), contentHeight \(st.contentHeight)")
                }
            }
        }
        return true
    }

    // MARK: - OCR

    /// ALEATORIA (semilla 0x7E1, 3000 números): cualquier número de 9–15 dígitos escrito con espacios, guiones,
    /// puntos o paréntesis entre dígitos queda cubierto entero por el patrón de teléfono; ninguna fecha AAAA-MM-DD lo activa.
    static func phonePattern() -> Bool {
        var rng = TestRNG(seed: 0x7E1)
        let phone = OCR.sensitivePatterns[1]
        let seps = ["", "", " ", "-", ".", ") ", " ("]
        for i in 0..<3000 {
            let digits = (0..<Int.random(in: 9...15, using: &rng)).map { _ in String(Int.random(in: 0...9, using: &rng)) }
            var s = Bool.random(using: &rng) ? "+" : ""
            for (k, d) in digits.enumerated() { s += d; if k < digits.count - 1 { s += seps[Int.random(in: 0..<seps.count, using: &rng)] } }
            let text = "Tel: \(s) fin"
            let ns = text as NSString
            let first = ns.rangeOfCharacter(from: .decimalDigits)
            let last = ns.rangeOfCharacter(from: .decimalDigits, options: .backwards)
            let covered = phone.matches(in: text, range: NSRange(location: 0, length: ns.length)).contains {
                $0.range.location <= first.location && NSMaxRange($0.range) >= NSMaxRange(last)
            }
            if !covered { return fallo("semilla 0x7E1, caso \(i): \"\(text)\" no queda cubierto") }
            let date = String(format: "%04d-%02d-%02d %02d:%02d", Int.random(in: 1900...2099, using: &rng), Int.random(in: 1...12, using: &rng), Int.random(in: 1...28, using: &rng),
                              Int.random(in: 0...23, using: &rng), Int.random(in: 0...59, using: &rng))
            if phone.firstMatch(in: date, range: NSRange(location: 0, length: (date as NSString).length)) != nil {
                return fallo("semilla 0x7E1, caso \(i): la fecha \(date) se toma por teléfono")
            }
        }
        return true
    }
}
