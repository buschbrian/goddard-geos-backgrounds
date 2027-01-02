import AppKit
import UniformTypeIdentifiers

/// SeaSaltBackground --icon out.png PHASE LONGITUDE FIELDS [--layer NAME] [the look options of --snapshot]
/// The app's own globe on a rounded square, 1024 pixels wide. tools/icon.sh has the choices used.
@MainActor
func drawIcon(to file: URL, folder: URL, species: Species, phase: Double, longitude: Double, style: Style) throws {
    let store = try FieldStore(species: species, folder: folder, isReadOnly: true), engine = Engine(stores: [store], show: Show(rawValue: species.rawValue)!)
    engine.seek(phase)
    var moment = engine.advance(to: 0)
    guard moment.pair != nil else { throw SetupError(description: "No field at that place in the loop") }
    moment.longitude = longitude
    // Drawn large with room around it, then cut out and made smaller.
    let size = CGSize(width: 2600, height: 2600), layout = Layout(size: size, free: CGRect(origin: .zero, size: size).insetBy(dx: 300, dy: 300))
    let painter = try Painter(earth: App.earth, widestGlobe: layout.radius * 2, format: .bgra8Unorm)
    painter.style = style
    let half = layout.radius * 1.12
    // Images count from the top.
    let cut = CGRect(x: layout.center.x - half, y: size.height - layout.center.y - half, width: 2 * half, height: 2 * half)
    guard let picture = painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)?.cropping(to: cut),
          let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw SetupError(description: "The icon was not drawn") }
    // Apple's grid for Mac icons: an 824-point tile in 1024.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.interpolationQuality = .high
    context.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
    context.clip()
    context.draw(picture, in: tile)
    guard let image = context.makeImage(), let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw SetupError(description: "The icon was not drawn") }
    CGImageDestinationAddImage(out, image, nil)
    guard CGImageDestinationFinalize(out) else { throw SetupError(description: "The icon was not saved") }
}
