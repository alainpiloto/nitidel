import AppKit

enum Tool: Int, CaseIterable {
    case select, arrow, rect, oval, line, highlighter, freehand, text, blur, counter, spotlight, crop

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .oval: return "circle"
        case .line: return "line.diagonal"
        case .highlighter: return "highlighter"
        case .freehand: return "scribble"
        case .text: return "textformat"
        case .blur: return "square.grid.3x3.fill"
        case .counter: return "1.circle"
        case .spotlight: return "flashlight.on.fill"
        case .crop: return "crop"
        }
    }

    var key: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .rect: return "r"
        case .oval: return "o"
        case .line: return "l"
        case .highlighter: return "h"
        case .freehand: return "f"
        case .text: return "t"
        case .blur: return "b"
        case .counter: return "n"
        case .spotlight: return "s"
        case .crop: return "x"
        }
    }

    var title: String {
        switch self {
        case .select: return "Seleccionar y mover"
        case .arrow: return "Flecha"
        case .rect: return "Rectángulo"
        case .oval: return "Óvalo"
        case .line: return "Línea"
        case .highlighter: return "Resaltador"
        case .freehand: return "Mano alzada"
        case .text: return "Texto"
        case .blur: return "Ocultar"
        case .counter: return "Pasos numerados"
        case .spotlight: return "Foco"
        case .crop: return "Recortar"
        }
    }

    /// Descripción corta para el tooltip de la barra de herramientas.
    var summary: String {
        switch self {
        case .select: return "Clic o recuadro para seleccionar; Mayús suma. Arrastra para mover o usa los tiradores."
        case .arrow: return "Arrastra para señalar algo. Mayús fija ángulos de 45°."
        case .rect: return "Arrastra para enmarcar una zona. Mayús hace un cuadrado."
        case .oval: return "Arrastra para rodear una zona. Mayús hace un círculo."
        case .line: return "Arrastra para trazar una línea recta. Mayús fija ángulos de 45°."
        case .highlighter: return "Arrastra sobre un texto para resaltarlo en color."
        case .freehand: return "Dibuja libremente con el ratón."
        case .text: return "Clic para escribir. Clic en un texto existente para editarlo."
        case .blur: return "Desenfoca con fuerza una zona. ⌘R tapa los datos sensibles con bloques opacos."
        case .counter: return "Cada clic coloca el siguiente número: 1, 2, 3…"
        case .spotlight: return "Destaca una zona y oscurece el resto de la captura."
        case .crop: return "Arrastra el área a conservar y pulsa ⏎. Doble clic restaura."
        }
    }

    /// Herramientas que se dibujan arrastrando un rectángulo.
    var isBoxed: Bool { [.rect, .oval, .highlighter, .blur, .spotlight, .crop].contains(self) }
}

struct Annotation {
    var tool: Tool
    var points: [CGPoint]          // coordenadas en píxeles de la imagen original (origen arriba-izquierda)
    var color: NSColor
    var width: CGFloat             // grosor en píxeles
    var text = ""
    var fontSize: CGFloat = 0      // píxeles
    var opaque = false             // ocultar: bloque opaco (⌘R) en vez de desenfoque

    var start: CGPoint { points.first ?? .zero }
    var end: CGPoint { points.last ?? .zero }
    var rect: CGRect { CGRect.from(start, end) }

    func bounds() -> CGRect {
        switch tool {
        case .text:
            return CGRect(origin: start, size: Renderer.textSize(self))
        case .counter:
            let r = Renderer.counterRadius(self)
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .freehand:
            return frame.insetBy(dx: -width * 2, dy: -width * 2)
        default:
            let pad = max(width * 2, 8)
            return rect.insetBy(dx: -pad, dy: -pad)
        }
    }

    mutating func move(by d: CGVector) {
        points = points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
    }

    var isSignificant: Bool {
        switch tool {
        case .freehand: return points.count > 2
        case .text, .counter: return true
        default: return hypot(end.x - start.x, end.y - start.y) > 4
        }
    }
}

enum Palette {
    static let colors: [NSColor] = ["#FF3B30", "#FF9500", "#FFCC00", "#34C759", "#0A84FF", "#AF52DE", "#1C1C1E", "#FFFFFF"]
        .map { NSColor(hex: $0) }
    static let strokePoints: [CGFloat] = [2, 3.5, 5.5, 8]
    static let fontPoints: [CGFloat] = [13, 18, 26, 38]
}

struct Backdrop: Equatable {
    var enabled = false
    var preset = 0

    static let presets: [(name: String, colors: [NSColor])] = [
        ("Índigo", [NSColor(hex: "#5B6CFF"), NSColor(hex: "#B07CF7")]),
        ("Coral", [NSColor(hex: "#FF9A8B"), NSColor(hex: "#FF5E8A")]),
        ("Menta", [NSColor(hex: "#3DD68C"), NSColor(hex: "#2BB8D9")]),
        ("Atardecer", [NSColor(hex: "#F9C846"), NSColor(hex: "#F2726F")]),
        ("Océano", [NSColor(hex: "#2E9BD6"), NSColor(hex: "#2B2D7C")]),
        ("Neutro", [NSColor(hex: "#ECEEF2"), NSColor(hex: "#D5D9E0")]),
        ("Grafito", [NSColor(hex: "#3A3F47"), NSColor(hex: "#16181C")]),
    ]
}

/// Estado editable de una captura: imagen base + anotaciones no destructivas.
final class EditorDocument {
    let base: CGImage
    let scale: CGFloat
    var annotations: [Annotation] = []
    var crop: CGRect
    var backdrop = Backdrop()
    var fileURL: URL?
    /// Desenfoques ya calculados por rectángulo: recalcularlos en cada redibujado al arrastrar es lento.
    var blurCache: [String: CGImage] = [:]

    struct State { var annotations: [Annotation]; var crop: CGRect; var backdrop: Backdrop }
    private var undoStack: [State] = []
    private var redoStack: [State] = []

    init(image: CGImage, scale: CGFloat) {
        base = image
        self.scale = scale
        crop = CGRect(origin: .zero, size: image.pixelSize)
    }

    var fullRect: CGRect { CGRect(origin: .zero, size: base.pixelSize) }

    var state: State {
        get { State(annotations: annotations, crop: crop, backdrop: backdrop) }
        set { annotations = newValue.annotations; crop = newValue.crop; backdrop = newValue.backdrop }
    }

    func checkpoint() {
        undoStack.append(state)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    @discardableResult func undo() -> Bool {
        guard let s = undoStack.popLast() else { return false }
        redoStack.append(state)
        state = s
        return true
    }

    @discardableResult func redo() -> Bool {
        guard let s = redoStack.popLast() else { return false }
        undoStack.append(state)
        state = s
        return true
    }
}

// MARK: - Edición de anotaciones (tiradores, deformar, voltear, girar)

/// Tirador de una anotación seleccionada: extremo de una flecha/línea o uno de los 8 puntos del marco
/// (0 arriba-izq, 1 arriba, 2 arriba-der, 3 der, 4 abajo-der, 5 abajo, 6 abajo-izq, 7 izq).
enum Handle: Equatable {
    case endpoint(Int)
    case box(Int)

    var isCorner: Bool { if case .box(let k) = self { return k % 2 == 0 }; return true }
}

extension Annotation {
    /// Marco geométrico (sin márgenes) donde se colocan los tiradores.
    var frame: CGRect {
        switch tool {
        case .text, .counter: return bounds()
        case .freehand:
            let xs = points.map(\.x), ys = points.map(\.y)
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                          width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        default: return rect
        }
    }

    var usesEndpoints: Bool { tool == .arrow || tool == .line }
    /// Texto y pasos numerados solo se escalan en proporción (cambia el tamaño de letra).
    var keepsAspect: Bool { tool == .text || tool == .counter }
    var canFlip: Bool { !keepsAspect }

    var handles: [(Handle, CGPoint)] {
        if usesEndpoints { return [(.endpoint(0), start), (.endpoint(points.count - 1), end)] }
        let f = frame
        let pts = [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.midX, y: f.minY), CGPoint(x: f.maxX, y: f.minY),
                   CGPoint(x: f.maxX, y: f.midY), CGPoint(x: f.maxX, y: f.maxY), CGPoint(x: f.midX, y: f.maxY),
                   CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.minX, y: f.midY)]
        return pts.indices.filter { !keepsAspect || $0 % 2 == 0 }.map { (.box($0), pts[$0]) }
    }

    /// Copia con el tirador `h` llevado a `p`. `self` es el estado al empezar el arrastre.
    /// - constrain: Mayús; 45° en extremos, proporción en esquinas.
    func resized(_ h: Handle, to p: CGPoint, constrain: Bool) -> Annotation {
        var a = self
        switch h {
        case .endpoint(let i):
            let other = i == 0 ? end : start
            a.points[i] = constrain ? Renderer.constrain(other, p, tool: tool) : p
        case .box(let k):
            let f = frame
            let left = [0, 6, 7].contains(k), right = [2, 3, 4].contains(k)
            let top = [0, 1, 2].contains(k), bottom = [4, 5, 6].contains(k)
            let ax = left ? f.maxX : f.minX, ay = top ? f.maxY : f.minY   // punto fijo
            var sx: CGFloat = 1, sy: CGFloat = 1
            if f.width > 0.5 { if left { sx = (ax - p.x) / f.width } else if right { sx = (p.x - ax) / f.width } }
            if f.height > 0.5 { if top { sy = (ay - p.y) / f.height } else if bottom { sy = (p.y - ay) / f.height } }
            if keepsAspect {
                let s = max(0.1, abs(sx - 1) > abs(sy - 1) ? sx : sy)
                a.fontSize = max(4, fontSize * s)
                let s2 = a.fontSize / fontSize
                let w = f.width * s2, hgt = f.height * s2
                let r = CGRect(x: left ? ax - w : ax, y: top ? ay - hgt : ay, width: w, height: hgt)
                a.points[0] = tool == .counter ? CGPoint(x: r.midX, y: r.midY) : r.origin
                return a
            }
            if constrain && h.isCorner {
                let m = max(abs(sx), abs(sy))
                sx = sx < 0 ? -m : m
                sy = sy < 0 ? -m : m
            }
            a.points = points.map { CGPoint(x: ax + ($0.x - ax) * sx, y: ay + ($0.y - ay) * sy) }
            // Marco plano en un eje: no hay nada que escalar, así que el extremo final sigue al puntero.
            if tool != .freehand {
                if f.width <= 0.5, left || right { a.points[1].x = p.x }
                if f.height <= 0.5, top || bottom { a.points[1].y = p.y }
            }
        }
        return a
    }

    mutating func flip(horizontal: Bool) {
        let c = CGPoint(x: frame.midX, y: frame.midY)
        points = points.map { horizontal ? CGPoint(x: 2 * c.x - $0.x, y: $0.y) : CGPoint(x: $0.x, y: 2 * c.y - $0.y) }
    }

    /// Gira 90° en el sentido de las agujas del reloj alrededor del centro del marco.
    mutating func rotate90() {
        let c = CGPoint(x: frame.midX, y: frame.midY)
        points = points.map { CGPoint(x: c.x - ($0.y - c.y), y: c.y + ($0.x - c.x)) }
    }
}
