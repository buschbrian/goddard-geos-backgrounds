import AppKit
import UniformTypeIdentifiers

/// SeaSaltBackground --snapshot out.png 1512x982@2 0.5 [folder of fields]
@MainActor
func snapshot(_ arguments: [String]) throws {
    guard (3...4).contains(arguments.count), let m = arguments[1].wholeMatch(of: /(\d+)x(\d+)@(\d)/), let phase = Double(arguments[2])
    else { throw SetupError(description: "Usage: --snapshot out.png WIDTHxHEIGHT@SCALE PHASE [FIELDS]") }
    let size = CGSize(width: Double(m.1)!, height: Double(m.2)!), scale = CGFloat(Double(m.3)!)
    let engine = Engine(store: try FieldStore(folder: arguments.count == 4 ? URL(filePath: arguments[3]) : FieldStore.defaultFolder))
    engine.seek(phase)
    let moment = engine.advance(to: 0)
    // Room for a menu bar and a Dock, as on a real desktop.
    let layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 70 - 34))
    let labels = LabelsLayer(pixelsPerPoint: scale)
    labels.frame = CGRect(origin: .zero, size: size)
    labels.place(layout)
    labels.update(moment, status: nil)
    let panels = PanelsLayer(pixelsPerPoint: scale)
    panels.frame = labels.frame
    panels.place(layout)
    if let window = engine.window { engine.statistics.computeNow(window) }
    panels.update(moment, stats: engine.statistics)
    let overlay = CALayer()
    overlay.frame = labels.frame
    overlay.addSublayer(labels)
    overlay.addSublayer(panels)
    let painter = try Painter(earth: App.earth, widestGlobe: min(size.width, size.height) * scale, format: .bgra8Unorm)
    guard let image = painter.snapshot(moment, store: engine.store, layout: layout, size: size, scale: scale, labels: overlay),
          let out = CGImageDestinationCreateWithURL(URL(filePath: arguments[0]) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw SetupError(description: "The snapshot was not drawn") }
    CGImageDestinationAddImage(out, image, nil)
    guard CGImageDestinationFinalize(out) else { throw SetupError(description: "The snapshot was not saved") }
}

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments.dropFirst()
    if arguments.first == "--snapshot" {
        do { try snapshot(Array(arguments.dropFirst())) } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
        exit(0)
    }
    if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 { exit(0) }
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
