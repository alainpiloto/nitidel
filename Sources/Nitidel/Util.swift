import AppKit
import ServiceManagement

extension CGImage {
    var pixelSize: CGSize { CGSize(width: width, height: height) }
}

extension CGRect {
    static func from(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

extension NSImage {
    /// Píxeles y escala (1×, 2×…) redondeada, para que un JPG a 96 ppp no acabe con escala 1,33.
    func cgImageWithScale() -> (CGImage, CGFloat)? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return (cg, size.width > 0 ? max(1, (CGFloat(cg.width) / size.width).rounded()) : 1)
    }
}

extension NSColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Color de contorno legible sobre este color.
    var contrasting: NSColor {
        let c = usingColorSpace(.sRGB) ?? self
        let lum = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
        return lum > 0.6 ? NSColor.black.withAlphaComponent(0.55) : NSColor.white.withAlphaComponent(0.9)
    }
}

/// Lee el color de un píxel (coordenadas con origen arriba-izquierda) en sRGB.
func pixelColor(_ img: CGImage, x: Int, y: Int) -> NSColor? {
    guard x >= 0, y >= 0, x < img.width, y < img.height,
          let one = img.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
          let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    var px = [UInt8](repeating: 0, count: 4)
    let ok: Bool = px.withUnsafeMutableBytes { buf in
        guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return true
    }
    guard ok else { return nil }
    return NSColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
}

enum ImageFile {
    static func rep(_ img: CGImage, scale: CGFloat) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: img)
        rep.size = NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        return rep
    }

    static func data(_ img: CGImage, scale: CGFloat, jpeg: Bool = false) -> Data? {
        let r = rep(img, scale: scale)
        return jpeg ? r.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                    : r.representation(using: .png, properties: [:])
    }

    @discardableResult
    static func write(_ img: CGImage, scale: CGFloat, to url: URL) -> Bool {
        let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let d = data(img, scale: scale, jpeg: jpeg) else { return false }
        return write(d, to: url)
    }

    @discardableResult
    static func write(_ data: Data, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

/// Miniaturas del menú Recientes: se generan reducidas (sin decodificar la imagen entera) y se guardan
/// en caché por ruta y fecha de modificación, porque el autoguardado reescribe el mismo archivo.
@MainActor
enum Thumbnail {
    private static var cache: [String: (date: Date, image: NSImage)] = [:]

    static func image(for url: URL) -> NSImage? {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if let c = cache[url.path], c.date == date { return c.image }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 144]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let h: CGFloat = 36, w = min(72, h * CGFloat(cg.width) / CGFloat(max(cg.height, 1)))
        let img = NSImage(cgImage: cg, size: CGSize(width: w, height: h))
        if cache.count > 30 { cache.removeAll() }   // los recientes son 15 como mucho
        cache[url.path] = (date, img)
        return img
    }
}

enum Clipboard {
    static func copy(_ img: CGImage, scale: CGFloat) {
        if let png = ImageFile.data(img, scale: scale) { copy(png: png) }
    }

    /// Solo PNG: un TIFF sin comprimir de una captura larga ocupa cientos de MB y las apps actuales leen PNG.
    static func copy(png: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
    }

    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func image() -> (CGImage, CGFloat)? {
        NSImage(pasteboard: NSPasteboard.general)?.cgImageWithScale()
    }
}

enum Prefs {
    private static let d = UserDefaults.standard

    static func register() {
        d.register(defaults: [
            "autoSave": true,
            "copyOnEsc": true,
            "windowBackdrop": true,
            "playSound": true,
            "backdropPreset": 0,
        ])
    }

    static var autoSave: Bool { get { d.bool(forKey: "autoSave") } set { d.set(newValue, forKey: "autoSave") } }
    static var copyOnEsc: Bool { get { d.bool(forKey: "copyOnEsc") } set { d.set(newValue, forKey: "copyOnEsc") } }
    static var windowBackdrop: Bool { get { d.bool(forKey: "windowBackdrop") } set { d.set(newValue, forKey: "windowBackdrop") } }
    static var playSound: Bool { get { d.bool(forKey: "playSound") } set { d.set(newValue, forKey: "playSound") } }
    static var backdropPreset: Int { get { d.integer(forKey: "backdropPreset") } set { d.set(newValue, forKey: "backdropPreset") } }

    static var saveFolder: URL {
        get {
            if let p = d.string(forKey: "saveFolder") { return URL(fileURLWithPath: p) }
            let pics = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Pictures")
            return pics.appendingPathComponent("Nitidel")
        }
        set { d.set(newValue.path, forKey: "saveFolder") }
    }

    static var recents: [URL] {
        (d.stringArray(forKey: "recents") ?? []).map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func addRecent(_ url: URL) {
        var list = (d.stringArray(forKey: "recents") ?? []).filter { $0 != url.path }
        list.insert(url.path, at: 0)
        d.set(Array(list.prefix(15)), forKey: "recents")
    }

    static var lastArea: (display: CGDirectDisplayID, rect: CGRect)? {
        get {
            guard let a = d.array(forKey: "lastArea") as? [Double], a.count == 5 else { return nil }
            return (CGDirectDisplayID(a[0]), CGRect(x: a[1], y: a[2], width: a[3], height: a[4]))
        }
        set {
            guard let v = newValue else { d.removeObject(forKey: "lastArea"); return }
            d.set([Double(v.display), v.rect.minX, v.rect.minY, v.rect.width, v.rect.height], forKey: "lastArea")
        }
    }

    static var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }
}

enum Naming {
    static func newFileURL(ext: String = "png") -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.dateFormat = "yyyy-MM-dd 'a las' HH.mm.ss"
        let folder = Prefs.saveFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = "Captura \(f.string(from: Date()))"
        var url = folder.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(n)).\(ext)")
            n += 1
        }
        return url
    }
}

func displayID(of screen: NSScreen) -> CGDirectDisplayID {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
}

func screenUnderMouse() -> NSScreen {
    let p = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
}

func symbolImage(_ name: String, _ label: String, size: CGFloat = 14) -> NSImage {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
    return NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(cfg)
        ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: label)!
}

func playCaptureSound() {
    if Prefs.playSound { NSSound(named: "Tink")?.play() }
}

extension NSFont {
    /// Fuente monoespaciada del sistema obtenida vía descriptor en lugar de `monospacedSystemFont(ofSize:weight:)`.
    /// En macOS 27.2, `monospacedSystemFont` puede devolver un puntero nulo (pese a no ser opcional en Swift)
    /// al competir con `com.apple.CoreText.InitShapingGlyphs`, causando una `NSInvalidArgumentException` en CoreText.
    static func safeMonospaced(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        if let d = systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.monospaced),
           let f = NSFont(descriptor: d, size: size) {
            return f
        }
        return monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

