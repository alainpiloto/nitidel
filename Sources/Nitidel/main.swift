import AppKit

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--selftest") {
    let dir = i + 1 < args.count ? URL(fileURLWithPath: args[i + 1]) : FileManager.default.temporaryDirectory
    exit(MainActor.assumeIsolated { SelfTest.run(outputDir: dir) })
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
