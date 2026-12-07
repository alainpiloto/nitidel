import AppKit

/// `Nitidel --selftest <carpeta>`: renderiza todas las herramientas y prueba OCR + ocultación
/// sobre una imagen sintética. No necesita permiso de Grabación de pantalla.
@MainActor
enum SelfTest {
    static func run(outputDir: URL) -> Int32 {
        let scale: CGFloat = 2
        let w = 1400, h = 900
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 1 }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let lines = [
            "Factura 2041 - Resumen del pedido",
            "Contacto: usuario.prueba@example.com",
            "Teléfono: +34 600 123 456",
            "API key: sk-live-ABCDEF1234567890abcdef",
            "Servidor interno 192.0.2.10",
        ]
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        for (i, l) in lines.enumerated() {
            NSAttributedString(string: l, attributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: 60, y: 60 + CGFloat(i) * 80))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let base = ctx.makeImage() else { return 1 }

        let doc = EditorDocument(image: base, scale: scale)
        let red = Palette.colors[0], blue = Palette.colors[4], yellow = Palette.colors[2]
        let sw = Palette.strokePoints[1] * scale, fs = Palette.fontPoints[1] * scale
        doc.annotations = [
            Annotation(tool: .arrow, points: [CGPoint(x: 1100, y: 700), CGPoint(x: 820, y: 520)], color: red, width: sw),
            Annotation(tool: .rect, points: [CGPoint(x: 40, y: 40), CGPoint(x: 780, y: 120)], color: blue, width: sw),
            Annotation(tool: .oval, points: [CGPoint(x: 900, y: 80), CGPoint(x: 1300, y: 260)], color: red, width: sw),
            Annotation(tool: .line, points: [CGPoint(x: 60, y: 480), CGPoint(x: 700, y: 480)], color: blue, width: sw),
            Annotation(tool: .highlighter, points: [CGPoint(x: 50, y: 210), CGPoint(x: 600, y: 270)], color: yellow, width: sw),
            Annotation(tool: .freehand, points: (0..<40).map { CGPoint(x: 900 + Double($0) * 10, y: 400 + sin(Double($0) / 3) * 30) }, color: red, width: sw),
            Annotation(tool: .text, points: [CGPoint(x: 820, y: 600)], color: red, width: sw, text: "¡Revisar esto!", fontSize: fs * 1.4),
            Annotation(tool: .counter, points: [CGPoint(x: 30, y: 180)], color: red, width: sw, fontSize: fs),
            Annotation(tool: .counter, points: [CGPoint(x: 30, y: 340)], color: red, width: sw, fontSize: fs),
            Annotation(tool: .spotlight, points: [CGPoint(x: 40, y: 600), CGPoint(x: 1360, y: 880)], color: red, width: sw),
        ]

        var ok = stitchTest(outputDir: outputDir)
        if !tallOCRTest() { ok = false }
        let textLines = OCR.recognizeSync(base)
        let text = OCR.text(from: textLines)
        print("OCR:\n\(text)\n")
        let rects = OCR.sensitiveRects(textLines)
        print("Datos sensibles detectados: \(rects.count)")
        for r in rects {
            doc.annotations.append(Annotation(tool: .blur, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], color: .black, width: 0, opaque: true))
        }
        // Desenfoque manual (herramienta B) sobre la primera línea: tampoco debe leerse.
        doc.annotations.append(Annotation(tool: .blur, points: [CGPoint(x: 50, y: 50), CGPoint(x: 760, y: 115)], color: red, width: sw))
        if !text.contains("Resumen") { print("FALLO: OCR no leyó la línea que se desenfoca"); ok = false }
        if !text.contains("example.com") { print("FALLO: OCR no leyó el email"); ok = false }
        if rects.count < 4 { print("FALLO: se esperaban ≥4 datos sensibles (email, teléfono, token, IP)"); ok = false }

        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        for (name, backdrop) in [("selftest-plain.png", false), ("selftest-backdrop.png", true)] {
            doc.backdrop = Backdrop(enabled: backdrop, preset: 0)
            guard let img = Renderer.export(doc),
                  ImageFile.write(img, scale: scale, to: outputDir.appendingPathComponent(name)) else {
                print("FALLO: no se pudo exportar \(name)")
                ok = false
                continue
            }
            print("\(name): \(img.width)×\(img.height)")
            // Lo ocultado no debe poder leerse en la imagen final.
            let leaked = OCR.text(from: OCR.recognizeSync(img))
            for secret in ["example.com", "sk-live", "600 123", "192.0.2", "Resumen"] where leaked.contains(secret) {
                print("FALLO: \"\(secret)\" sigue visible en \(name)")
                ok = false
            }
        }
        // Fechas e importes no son datos sensibles; los teléfonos sí.
        func sensitive(_ s: String) -> Bool {
            OCR.sensitivePatterns.contains { $0.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
        }
        for s in ["Fecha 2026-10-20 19:46", "Total 1.234.567,89 €", "Pedido del 20.10.2026"] where sensitive(s) {
            print("FALLO: \"\(s)\" se marcó como dato sensible")
            ok = false
        }
        for s in ["Tel. +34 600 123 456", "(555) 123-4567"] where !sensitive(s) {
            print("FALLO: \"\(s)\" no se detectó como teléfono")
            ok = false
        }
        if !editingTest(doc.annotations, image: base) { ok = false }
        if !BugPropertyTests.run() { print("FALLO: tests de propiedad de bugs"); ok = false }
        if !InvariantTests.run() { print("FALLO: invariantes"); ok = false }
        // Renderiza la ventana del editor fuera de pantalla para revisar la interfaz.
        _ = NSApplication.shared
        doc.backdrop.enabled = false
        let editor = EditorController(image: base, scale: scale, backdrop: true)
        editor.doc.annotations = doc.annotations
        editor.documentChanged()
        editor.select(tool: .select)
        editor.canvas.selected = 2   // el óvalo, para ver los tiradores
        if let view = editor.window.contentView {
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: outputDir.appendingPathComponent("selftest-editor.png"))
                print("selftest-editor.png: \(Int(view.bounds.width))×\(Int(view.bounds.height)) pt")
            }
        }
        // Regresión macOS 27.2: pedir fuente monoespaciada en cada repintado no debe devolver nulo ni fallar en CoreText.
        for i in 0..<500 {
            autoreleasepool {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.safeMonospaced(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white]
                let sz = NSAttributedString(string: "#AABBCC   \(i), \(i + 1)", attributes: attrs).size()
                if sz.width <= 0 || sz.height <= 0 { ok = false }
            }
        }
        print(ok ? "SELFTEST OK" : "SELFTEST FALLÓ")
        return ok ? 0 : 1
    }

    /// Tiradores, deformación, voltear, girar, duplicar y orden de capas.
    static func editingTest(_ list: [Annotation], image: CGImage) -> Bool {
        var ok = true
        func check(_ cond: Bool, _ msg: String) { if !cond { print("FALLO edición: \(msg)"); ok = false } }
        func near(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
        }
        let rect = list.first { $0.tool == .rect }!
        let free = list.first { $0.tool == .freehand }!
        let arrow = list.first { $0.tool == .arrow }!
        let text = list.first { $0.tool == .text }!
        let counter = list.first { $0.tool == .counter }!

        check(near(rect.resized(.box(4), to: CGPoint(x: 900, y: 300), constrain: false).frame, CGRect(x: 40, y: 40, width: 860, height: 260)),
              "esquina abajo-derecha")
        check(near(rect.resized(.box(7), to: CGPoint(x: 0, y: 999), constrain: false).frame, CGRect(x: 0, y: 40, width: 780, height: 80)),
              "lado izquierdo solo cambia el ancho")
        let sq = rect.resized(.box(4), to: CGPoint(x: 780 + 740, y: 130), constrain: true).frame
        check(abs(sq.width / sq.height - rect.frame.width / rect.frame.height) < 0.01, "Mayús mantiene la proporción")
        let f0 = free.frame
        let stretched = free.resized(.box(3), to: CGPoint(x: f0.maxX + f0.width, y: 0), constrain: false)
        check(near(stretched.frame, CGRect(x: f0.minX, y: f0.minY, width: f0.width * 2, height: f0.height)), "deformar mano alzada")
        check(arrow.resized(.endpoint(1), to: CGPoint(x: 5, y: 6), constrain: false).end == CGPoint(x: 5, y: 6), "mover extremo")
        let t2 = text.resized(.box(4), to: CGPoint(x: text.frame.minX + text.frame.width * 2, y: text.frame.maxY), constrain: false)
        check(abs(t2.fontSize - text.fontSize * 2) < 0.01 && t2.start == text.start, "escalar texto")
        let c2 = counter.resized(.box(0), to: CGPoint(x: counter.frame.minX - counter.frame.width, y: counter.frame.minY), constrain: false)
        check(abs(c2.frame.width - counter.frame.width * 2) < 0.5 && abs(c2.frame.maxX - counter.frame.maxX) < 0.5, "escalar paso numerado")

        var g = free
        g.flip(horizontal: true); g.flip(horizontal: true)
        check(zip(g.points, free.points).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.01 }, "voltear dos veces")
        var r = rect
        r.rotate90()
        check(near(r.frame, CGRect(x: rect.frame.midX - 40, y: rect.frame.midY - 370, width: 80, height: 740)), "girar 90°")
        for _ in 0..<3 { r.rotate90() }
        check(near(r.frame, rect.frame), "cuatro giros vuelven al inicio")

        let doc = EditorDocument(image: image, scale: 2)
        doc.annotations = [rect, free, arrow]
        let canvas = CanvasView(doc: doc)
        canvas.tool = .select
        canvas.selected = 0
        canvas.duplicateSelection()
        check(doc.annotations.count == 4 && canvas.selected == 3 && doc.annotations[3].start == CGPoint(x: 64, y: 64), "duplicar")
        canvas.reorderSelection(-2)
        check(canvas.selected == 0 && doc.annotations[1].tool == .rect && doc.annotations[0].start.x == 64, "enviar al fondo")
        canvas.reorderSelection(1)
        check(canvas.selected == 1 && doc.annotations[1].start.x == 64, "traer adelante")
        doc.undo(); doc.undo(); doc.undo()
        check(doc.annotations.count == 3, "deshacer duplicar")

        // Selección múltiple: copiar, pegar, cortar y eliminar, todo con deshacer.
        canvas.selectAll()
        check(canvas.selection.count == 3 && canvas.selected == nil, "seleccionar todo")
        canvas.copySelection()
        canvas.paste()
        check(doc.annotations.count == 6 && canvas.selection == IndexSet(3..<6) && doc.annotations[3].start.x == rect.start.x + 24,
              "pegar varios desplazados")
        canvas.paste()
        check(doc.annotations.count == 9 && doc.annotations[6].start.x == rect.start.x + 48, "segundo pegado más desplazado")
        canvas.selection = [0, 2]
        canvas.cutSelection()
        check(doc.annotations.count == 7 && doc.annotations[0].tool == .freehand && canvas.selection.isEmpty, "cortar")
        canvas.paste()
        check(doc.annotations.count == 9 && doc.annotations[7].start == rect.start, "pegar lo cortado en su sitio")
        canvas.selection = [0, 1, 2]
        canvas.deleteSelection()
        check(doc.annotations.count == 6, "eliminar varios")
        doc.undo(); doc.undo(); doc.undo(); doc.undo(); doc.undo()
        check(doc.annotations.count == 3 && doc.annotations[0].tool == .rect, "deshacer pegar, cortar y eliminar")

        // Confirmar un texto sin cambiarlo no deja un paso de deshacer vacío.
        let tdoc = EditorDocument(image: image, scale: 2)
        tdoc.annotations = [text]
        let tc = CanvasView(doc: tdoc)
        tc.beginText(at: text.start, editing: 0)
        tc.commitText()
        check(!tdoc.undo() && tdoc.annotations[0].text == text.text, "editar texto sin cambios")
        print(ok ? "Edición OK" : "Edición: hay fallos")
        return ok
    }

    /// Capturas altas: sin dividir en franjas, Vision no lee ninguna línea (1800×2700 y 1800×30000 px).
    /// Cada línea debe salir una sola vez y su caja debe caer donde se dibujó.
    static func tallOCRTest() -> Bool {
        [(1800, 2700), (3000, 3900), (1800, 30000)].allSatisfy { tallOCRTest(width: $0.0, height: $0.1) }
    }

    static func tallOCRTest(width w: Int, height h: Int) -> Bool {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        // Una línea cada ~600 px y otras justo en los bordes entre franjas (cada 1000 px) para probar el solape.
        let main = Array(stride(from: 80, to: h - 100, by: 610))
        let ys = main + stride(from: 990, to: h - 100, by: 3000).filter { e in !main.contains { abs($0 - e) < 80 } }
        for (i, y) in ys.enumerated() {
            NSAttributedString(string: "Contacto \(i): persona\(i)@example.com", attributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: 60 + CGFloat(i % 4) * 200, y: CGFloat(y)))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let img = ctx.makeImage() else { return false }
        let lines = OCR.recognizeSync(img)
        let rects = OCR.sensitiveRects(lines)
        let found = lines.filter { $0.string.contains("@example.com") }
        let misplaced = found.filter { l in !ys.contains { abs(CGFloat($0) + 20 - l.rect.midY) < 30 } }
        print("OCR en \(w)×\(h): \(found.count) emails leídos, \(rects.count) ocultados (esperado \(ys.count)), \(misplaced.count) fuera de sitio")
        let ok = found.count == ys.count && rects.count == ys.count && misplaced.isEmpty
        if !ok {
            print("FALLO: OCR en captura alta \(w)×\(h)")
            for l in found {
                let covered = rects.contains { $0.intersects(l.rect) }
                print("  línea [covered=\(covered)] y=\(Int(l.rect.midY)): \(l.string)")
            }
        }
        return ok
    }

    /// Simula una página larga con cabecera y pie fijos, la "desplaza" con pasos irregulares y comprueba la unión.
    static func stitchTest(outputDir: URL) -> Bool {
        let w = 900, pageH = 5000, viewH = 700, header = 50, footer = 60
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let pctx = CGContext(data: nil, width: w, height: pageH, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        pctx.setFillColor(NSColor.white.cgColor)
        pctx.fill(CGRect(x: 0, y: 0, width: w, height: pageH))
        pctx.translateBy(x: 0, y: CGFloat(pageH))
        pctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: pctx, flipped: true)
        for i in 0..<(pageH / 46) {
            let y = CGFloat(i * 46)
            if i % 7 == 3 {
                NSColor(hue: CGFloat(i % 11) / 11, saturation: 0.5, brightness: 0.9, alpha: 1).setFill()
                NSRect(x: 40 + CGFloat(i % 5) * 60, y: y + 4, width: 300, height: 36).fill()
            }
            NSAttributedString(string: "Línea \(i) · elemento \(i * 37 % 101) — texto de prueba \(String(repeating: "▮", count: i % 9))",
                               attributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: 40 + CGFloat(i % 3) * 20, y: y + 8))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let page = pctx.makeImage() else { return false }

        func frame(at offset: Int) -> CGImage? {
            guard let c = CGContext(data: nil, width: w, height: viewH, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let part = page.cropping(to: CGRect(x: 0, y: offset, width: w, height: viewH)) else { return nil }
            c.draw(part, in: CGRect(x: 0, y: 0, width: w, height: viewH))
            c.setFillColor(NSColor(hex: "#223355").cgColor)
            c.fill(CGRect(x: 0, y: viewH - header, width: w, height: header))   // cabecera fija
            c.setFillColor(NSColor(hex: "#E8E8EE").cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: footer))                // pie fijo
            c.setFillColor(NSColor(hex: "#FF3B30").cgColor)
            c.fill(CGRect(x: 20, y: 15, width: 120, height: 30))
            return c.makeImage()
        }

        let offsets = [0, 0, 137, 390, 391, 650, 1003, 1290, 1777, 2101, 2400]
        guard let first = frame(at: 0) else { return false }
        let st = ScrollStitcher(first: first)
        var steps: [ScrollStitcher.Step] = []
        for o in offsets.dropFirst() { if let f = frame(at: o) { steps.append(st.add(f)) } }
        print("Pasos de unión: \(steps)")
        guard let out = st.image() else { print("FALLO: sin imagen unida"); return false }
        _ = ImageFile.write(out, scale: 1, to: outputDir.appendingPathComponent("selftest-scroll.png"))

        let expected = viewH + offsets.last!
        var ok = out.height == expected
        print("Captura con desplazamiento: \(out.width)×\(out.height) (esperado alto \(expected))")
        // El contenido entre cabecera y pie debe coincidir fila a fila con la página original.
        let a = ScrollStitcher.signature(out, columns: 64), b = ScrollStitcher.signature(page, columns: 64)
        var worst = 0.0
        if ok {
            for y in stride(from: header, to: expected - footer, by: 7) {
                var d = 0
                for c in 0..<64 { d += abs(Int(a[y * 64 + c]) - Int(b[y * 64 + c])) }
                worst = max(worst, Double(d) / 64)
            }
            print("Diferencia máxima por fila: \(String(format: "%.2f", worst))")
            ok = worst < 3
        }
        // Desplazamiento lento: ~300 pasos de 7–15 px.
        var slow = [0]
        var seed: UInt64 = 42
        while slow.last! < pageH - viewH - 20 && slow.count < 320 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            slow.append(slow.last! + 7 + Int(seed >> 33) % 9)
        }
        let st2 = ScrollStitcher(first: first)
        var lost = 0
        var prev = 0
        for o in slow.dropFirst() {
            if let f = frame(at: o), st2.add(f) != .moved(o - prev) { lost += 1 }
            prev = o
        }
        let slowExpected = viewH + slow.last!
        let slowOut = st2.image()
        print("Desplazamiento lento: \(slow.count - 1) pasos, \(lost) fallidos, alto \(slowOut?.height ?? 0) (esperado \(slowExpected))")
        if lost > 0 || slowOut?.height != slowExpected { ok = false }
        if let so = slowOut, so.height == slowExpected {
            let sa = ScrollStitcher.signature(so, columns: 64)
            for y in stride(from: header, to: slowExpected - footer, by: 5) {
                var d = 0
                for c in 0..<64 { d += abs(Int(sa[y * 64 + c]) - Int(b[y * 64 + c])) }
                if Double(d) / 64 > 3 { print("FALLO: fila \(y) no coincide"); ok = false; break }
            }
        }
        let expectedSteps: [ScrollStitcher.Step] = [.same, .moved(137), .moved(253), .moved(1), .moved(259), .moved(353), .moved(287), .moved(487), .moved(324), .moved(299)]
        if steps != expectedSteps { print("FALLO: pasos inesperados"); ok = false }
        if !ok { print("FALLO: captura con desplazamiento") }
        return ok
    }
}
