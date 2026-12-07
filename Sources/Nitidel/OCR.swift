import AppKit
import Vision

/// Línea reconocida, con su franja de origen para pasar cajas de Vision a píxeles de la imagen completa.
struct TextLine {
    let candidate: VNRecognizedText
    let tile: CGRect               // píxeles de la imagen completa, origen arriba-izquierda
    let rect: CGRect               // ídem, caja de la línea

    var string: String { candidate.string }

    /// Caja normalizada de Vision (origen abajo-izquierda, relativa a la franja) → píxeles de la imagen completa.
    func pixelRect(_ box: CGRect) -> CGRect { TextLine.pixelRect(box, in: tile) }

    static func pixelRect(_ box: CGRect, in tile: CGRect) -> CGRect {
        CGRect(x: tile.minX + box.minX * tile.width, y: tile.minY + (1 - box.maxY) * tile.height,
               width: box.width * tile.width, height: box.height * tile.height)
    }
}

enum OCR {
    static func request() -> VNRecognizeTextRequest {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = true
        r.recognitionLanguages = ["es-ES", "en-US"]
        return r
    }

    /// Vision reduce las imágenes altas y el texto deja de leerse (1800×2700 px y 1800×30000 px: 0 líneas),
    /// así que todo lo que pase de `tileH` px de alto se lee en franjas que se solapan `overlap` px.
    /// Cada franja se queda solo con las líneas cuyo centro cae en su mitad del solape: sin duplicados
    /// ni líneas cortadas mientras midan menos que el solape.
    static func recognizeSync(_ img: CGImage) -> [TextLine] {
        let w = img.width, h = img.height
        let tileH = 1200, overlap = 200
        var tops = [0]
        while tops.last! + tileH < h { tops.append(tops.last! + tileH - overlap) }
        var out: [TextLine] = []
        for (i, top) in tops.enumerated() {
            let tile = CGRect(x: 0, y: top, width: w, height: min(tileH, h - top))
            let piece = tops.count == 1 ? img : img.cropping(to: tile)
            guard let piece else { continue }
            let r = request()
            try? VNImageRequestHandler(cgImage: piece).perform([r])
            let ownTop = i == 0 ? 0 : CGFloat(top + overlap / 2)
            let ownBottom = i == tops.count - 1 ? CGFloat(h) : CGFloat(tops[i + 1] + overlap / 2)
            for o in r.results ?? [] {
                guard let c = o.topCandidates(1).first else { continue }
                let rect = TextLine.pixelRect(o.boundingBox, in: tile)
                if rect.midY >= ownTop && rect.midY < ownBottom { out.append(TextLine(candidate: c, tile: tile, rect: rect)) }
            }
        }
        return out
    }

    static func recognize(_ img: CGImage, completion: @escaping @MainActor ([TextLine]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let lines = recognizeSync(img)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(lines) } }
        }
    }

    /// Reconoce el texto, lo copia al portapapeles y avisa con un toast.
    @MainActor
    static func copyText(from img: CGImage) {
        Toast.show("Reconociendo texto…", symbol: "text.viewfinder", duration: 10)
        recognize(img) { lines in
            let text = OCR.text(from: lines)
            if text.isEmpty {
                Toast.show("No se encontró texto", symbol: "exclamationmark.triangle.fill")
            } else {
                Clipboard.copy(text)
                let n = text.split(separator: "\n").count
                Toast.show("Texto copiado · \(n) \(n == 1 ? "línea" : "líneas")", symbol: "text.viewfinder")
            }
        }
    }

    /// Une las líneas en orden de lectura natural (arriba→abajo, izquierda→derecha).
    static func text(from lines: [TextLine]) -> String {
        var rows: [[TextLine]] = []
        for item in lines.sorted(by: { $0.rect.midY < $1.rect.midY }) {
            if let i = rows.firstIndex(where: { row in
                guard let f = row.first else { return false }
                return abs(f.rect.midY - item.rect.midY) < min(f.rect.height, item.rect.height) * 0.5
            }) {
                rows[i].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.map { $0.sorted { $0.rect.minX < $1.rect.minX }.map(\.string).joined(separator: " ") }
            .joined(separator: "\n")
    }

    // MARK: - Datos sensibles

    static let sensitivePatterns: [NSRegularExpression] = [
        #"[A-Z0-9.!#$%&'*+/=?^_`{|}~\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}"#,                    // email (RFC 5322 local-part)
        // teléfono / cuenta (≥9 dígitos). No empieza a mitad de un número con puntos o guiones, ni en una fecha ISO,
        // ni en una fecha seguida de hora, ni en un importe con millares (con decimales o moneda detrás).
        #"(?<!\d)(?<!\d[-.])(?!\d{4}-\d{2}-\d{2})(?!(?:\d{4}[-.]\d{1,2}[-.]\d{1,2}|\d{1,2}[-.]\d{1,2}[-.]\d{4})[ T]\d{1,2}[:.]\d{2}\b)"#
            + #"(?!\d{1,3}(?:\.\d{3}){2,}(?:,\d|\s?[€$]))\+?(?=(?:[\s\-().]*\d){9})\d[\d\s\-().]{7,}\d"#,
        #"\b[A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]{4}){3,7}(?:[ ]?[A-Z0-9]{1,3})?\b"#,           // IBAN (el último grupo puede tener 1–3)
        #"\b(?:(?:sk|pk|rk)[_\-.]|gh[opusr]_|github_pat|xox[abpr]|AKIA|AIza|eyJ)[A-Za-z0-9_\-.]{8,}"#, // claves / tokens conocidos (no «skateboard»)
        #"\b(?=[A-Za-z0-9_\-]*\d)(?=[A-Za-z0-9_\-]*[A-Za-z])[A-Za-z0-9_\-]{24,}\b"#,    // cadenas tipo secreto
        #"\b\d{1,3}(?:\.\d{1,3}){3}\b(?!,\d|\s?[€$])"#,                                // IPv4 (no importes)
        // shortcut: solo claves base64 de 40 caracteres (AWS); con otra longitud y «/» o «+» no se detectan. Ampliar si aparecen.
        #"(?<![A-Za-z0-9/+=])(?=[A-Za-z0-9/+]*\d)[A-Za-z0-9/+]{40}(?![A-Za-z0-9/+=])"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Rectángulos (en píxeles, origen arriba-izquierda) de emails, teléfonos, IBAN, tokens e IPs.
    static func sensitiveRects(_ lines: [TextLine]) -> [CGRect] {
        var out: [CGRect] = []
        for line in lines {
            let s = line.string
            for re in sensitivePatterns {
                for m in re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
                    guard let range = Range(m.range, in: s) else { continue }
                    let r: CGRect
                    if let box = try? line.candidate.boundingBox(for: range)?.boundingBox,
                       box.width > 0, box.height > 0 {
                        r = line.pixelRect(box)
                    } else {
                        r = line.rect
                    }
                    let padded = r.insetBy(dx: -r.height * 0.15, dy: -r.height * 0.2)
                    if !out.contains(where: { $0.contains(padded) }) { out.append(padded) }
                }
            }
        }
        return out
    }
}
