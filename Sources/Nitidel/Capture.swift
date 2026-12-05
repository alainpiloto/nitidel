import AppKit
import ScreenCaptureKit

struct ScreenShot {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
}

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect   // coordenadas globales de AppKit (origen abajo-izquierda)
}

enum CaptureError: LocalizedError {
    case noDisplay, noWindow
    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No se encontró la pantalla"
        case .noWindow: return "No se encontró la ventana"
        }
    }
}

@MainActor
enum Capturer {
    /// Congela una o todas las pantallas (sin el cursor ni las ventanas de esta app).
    static func captureScreens(only target: NSScreen? = nil) async throws -> [ScreenShot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let own = content.applications.filter { $0.processID == getpid() }
        var jobs: [(screen: NSScreen, filter: SCContentFilter, config: SCStreamConfiguration)] = []
        for screen in target.map({ [$0] }) ?? NSScreen.screens {
            guard let d = content.displays.first(where: { $0.displayID == displayID(of: screen) }) else { continue }
            let filter = SCContentFilter(display: d, excludingApplications: own, exceptingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let cfg = SCStreamConfiguration()
            cfg.width = Int(filter.contentRect.width * scale)
            cfg.height = Int(filter.contentRect.height * scale)
            cfg.showsCursor = false
            cfg.captureResolution = .best
            jobs.append((screen, filter, cfg))
        }
        if jobs.isEmpty { throw CaptureError.noDisplay }
        // Todas las pantallas a la vez: con dos monitores, la capa aparece en la mitad de tiempo.
        let images = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (i, job) in jobs.enumerated() {
                let filter = job.filter, cfg = job.config
                group.addTask { (i, try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)) }
            }
            var out: [Int: CGImage] = [:]
            for try await (i, img) in group { out[i] = img }
            return out
        }
        return jobs.enumerated().compactMap { i, job in
            images[i].map { ScreenShot(screen: job.screen, image: $0, scale: CGFloat(job.filter.pointPixelScale)) }
        }
    }

    /// Captura una ventana sola, limpia y con esquinas transparentes, aunque esté tapada.
    static func captureWindow(id: CGWindowID) async throws -> (CGImage, CGFloat) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let w = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let scale = CGFloat(filter.pointPixelScale)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(filter.contentRect.width * scale)
        cfg.height = Int(filter.contentRect.height * scale)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        cfg.shouldBeOpaque = false
        cfg.captureResolution = .best
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return (img, scale)
    }
}

enum WindowList {
    /// Ventanas normales visibles, de delante hacia atrás.
    static func onScreen() -> [WindowInfo] {
        guard let arr = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        return arr.compactMap { d in
            guard (d[kCGWindowLayer as String] as? Int) == 0,
                  let pid = (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != getpid(),
                  let id = (d[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let bd = d[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  r.width > 40, r.height > 40,
                  ((d[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0.05 else { return nil }
            return WindowInfo(id: id, pid: pid, frame: CGRect(x: r.minX, y: mainH - r.maxY, width: r.width, height: r.height))
        }
    }

    static func frontmost() -> WindowInfo? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return onScreen().first { $0.pid == pid }
    }
}
