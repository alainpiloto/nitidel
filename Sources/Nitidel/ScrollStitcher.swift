import CoreGraphics

/// Une fotogramas consecutivos de una zona que se desplaza hacia abajo.
/// Compara una firma reducida (64 columnas en gris por fila) para hallar cuántos píxeles se movió el contenido,
/// y descuenta barras fijas (cabeceras y pies de página pegajosos) para no repetirlas.
final class ScrollStitcher {
    enum Step: Equatable { case moved(Int), same, lost }

    let width: Int
    let height: Int
    let maxHeight: Int
    private let columns = 64
    private var lastFrame: CGImage
    private var lastSig: [UInt8]
    private var footer: Int?
    /// Franjas ya confirmadas, de arriba abajo. Son copias propias: recortar con `cropping(to:)`
    /// mantendría vivo el fotograma entero y la memoria crecería sin límite en desplazamientos lentos.
    private var pieces: [CGImage] = []
    private(set) var contentHeight: Int

    init(first: CGImage, maxHeight: Int = 40_000) {
        width = first.width
        height = first.height
        self.maxHeight = maxHeight
        lastFrame = first
        lastSig = ScrollStitcher.signature(first, columns: 64)
        contentHeight = first.height
    }

    var isFull: Bool { contentHeight >= maxHeight }

    func add(_ frame: CGImage) -> Step {
        guard frame.width == width, frame.height == height, !isFull else { return .lost }
        let sig = ScrollStitcher.signature(frame, columns: columns)
        let margin = max(4, height / 10)
        if error(lastSig, sig, shift: 0, from: margin, to: height - margin, limit: .infinity) < 1.0 { return .same }

        // Filas idénticas en la misma posición aunque el contenido se movió = barra fija (cabecera arriba, pie abajo).
        // shortcut: barras fijas de hasta un tercio del alto; con barras más altas la captura no avanza. Subir el tope si aparecen.
        func fixedRows(_ row: (Int) -> Int) -> Int {
            var n = 0
            while n < height / 3, rowDiff(lastSig, sig, rowA: row(n), rowB: row(n)) < 1.5 { n += 1 }
            return n
        }
        let bottom = footer ?? fixedRows { height - 1 - $0 }
        // Las filas comparadas evitan el margen superior/inferior en ambos fotogramas. Si así no encaja,
        // se repite descontando las barras fijas más altas que el margen.
        var best: (shift: Int, err: Double) = (0, .infinity)
        for (top, f) in [(0, footer ?? 0), (fixedRows { $0 }, bottom)] where best.err >= 6 {
            let from = max(margin, top), to = height - max(margin, f)
            guard to - from > 24 else { continue }
            for s in 1...(to - from - 24) {
                let e = error(lastSig, sig, shift: s, from: s + from, to: to, limit: best.err)
                if e < best.err - 0.01 { best = (s, e) }
            }
        }
        guard best.err < 6 else { return .lost }
        let s = best.shift

        if footer == nil {
            footer = min(bottom, height - s - 1)
            if let top = ScrollStitcher.copyRows(lastFrame, 0..<(height - footer!)) { pieces.append(top) }
            contentHeight = height - footer!
        }
        let ft = footer!
        let start = max(0, height - ft - s)
        if let strip = ScrollStitcher.copyRows(frame, start..<(height - ft)) { pieces.append(strip) }
        contentHeight += height - ft - start
        lastFrame = frame
        lastSig = sig
        return .moved(s)
    }

    /// Imagen final: trozos confirmados + barra inferior del último fotograma.
    func image() -> CGImage? {
        guard !pieces.isEmpty else { return lastFrame }
        let ft = footer ?? 0
        let total = min(maxHeight, pieces.reduce(0) { $0 + $1.height } + ft)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: total, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var y = 0 // desde arriba
        let footerPart = ft > 0 ? lastFrame.cropping(to: CGRect(x: 0, y: height - ft, width: width, height: ft)) : nil
        for part in pieces + [footerPart].compactMap({ $0 }) where y < total {
            ctx.draw(part, in: CGRect(x: 0, y: total - y - part.height, width: width, height: part.height))
            y += min(part.height, total - y)
        }
        return ctx.makeImage()
    }

    private static func copyRows(_ img: CGImage, _ rows: Range<Int>) -> CGImage? {
        guard !rows.isEmpty, let part = img.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: img.width, height: rows.count)),
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: img.width, height: rows.count, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: img.width, height: rows.count))
        return ctx.makeImage()
    }

    // MARK: - Comparación

    /// Por fila: luminancia media de `columns` franjas verticales. Se calcula a mano a resolución completa
    /// (escalar con Core Graphics mezcla filas vecinas y rompe la comparación con desplazamientos impares).
    static func signature(_ img: CGImage, columns: Int) -> [UInt8] {
        let w = img.width, h = img.height
        var out = [UInt8](repeating: 0, count: columns * h)
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let bins = (0...columns).map { $0 * w / columns }
        for r in 0..<h {
            let row = r * w
            for c in 0..<columns {
                var sum = 0
                for x in bins[c]..<bins[c + 1] { sum += Int(px[row + x]) }
                out[r * columns + c] = UInt8(sum / max(1, bins[c + 1] - bins[c]))
            }
        }
        return out // fila 0 = arriba
    }

    private func rowDiff(_ a: [UInt8], _ b: [UInt8], rowA: Int, rowB: Int) -> Double {
        // Se ignoran las 2 franjas de la derecha: ahí aparece la barra de desplazamiento, que se mueve.
        let used = columns - 2
        var sum = 0
        let oa = rowA * columns, ob = rowB * columns
        for c in 0..<used { sum += abs(Int(a[oa + c]) - Int(b[ob + c])) }
        return Double(sum) / Double(used)
    }

    /// Error medio comparando la fila r de A con la fila r - shift de B, en ~120 filas muestreadas.
    private func error(_ a: [UInt8], _ b: [UInt8], shift: Int, from: Int, to: Int, limit: Double) -> Double {
        guard to - from >= 16 else { return .infinity }
        let step = max(1, (to - from) / 120)
        var sum = 0.0, n = 0
        var r = from
        while r < to {
            sum += rowDiff(a, b, rowA: r, rowB: r - shift)
            n += 1
            if n >= 12, sum / Double(n) > limit * 1.5 { return .infinity }
            r += step
        }
        return n == 0 ? .infinity : sum / Double(n)
    }
}
