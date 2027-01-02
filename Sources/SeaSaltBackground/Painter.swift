import AppKit
import ImageIO
import Metal
import SaltCore

struct SetupError: Error, CustomStringConvertible { let description: String }

/// Swift's handle on the C++ renderer.
@MainActor
final class Painter {
    let device: MTLDevice
    private let renderer: OpaquePointer
    private let earth: URL, width: Int
    /// With the city lights at half their size each way.
    let isLighter: Bool
    private(set) var hasLights = true
    let hasBorders: Bool
    private(set) var hasLand = false
    var showsBorders = true
    private var loading: Task<Bool, Never>?
    /// Set before a sun is drawn, or its first frame waits for the shaders.
    var readiesSun = false { didSet { prepare(); if let glassStyle { prepare(glassStyle) } } }
    /// The look last readied for the glass, which is readied again when the sun comes or goes.
    private var glassStyle: Style?
    private func prepare() { salt_renderer_prepare(renderer, style.core(layers: 1).look, style.globe.core, readiesSun) }
    var style = Style() {
        didSet {
            prepare()
            // Only a night globe shows the city lights, and they take 70 MB on a large screen, or 140 on an M1.
            if style.showsLights {
                if !hasLights { hasLights = Self.loadLights(earth, width, Handle(renderer: renderer)) }
            } else if hasLights {
                salt_renderer_set_lights(renderer, nil, 0, 0)
                hasLights = false
            }
        }
    }

    /// Reads the city lights again in the background, before a style that shows them. False if that failed.
    func prepareLights() async -> Bool {
        if hasLights { return true }
        let (earth, width, handle) = (earth, width, Handle(renderer: renderer))
        let work = loading ?? Task.detached { Self.loadLights(earth, width, handle) }
        loading = work
        hasLights = await work.value
        loading = nil
        return hasLights
    }

    private struct Handle: @unchecked Sendable { let renderer: OpaquePointer }

    nonisolated private static func loadLights(_ earth: URL, _ width: Int, _ handle: Handle) -> Bool {
        guard let picture = pixels(earth, width) else { return false }
        return salt_renderer_set_lights(handle.renderer, picture.data!.assumingMemoryBound(to: UInt8.self), UInt32(picture.width), UInt32(picture.height))
    }

    nonisolated private static func pixels(_ earth: URL, _ width: Int) -> CGContext? {
        guard let source = CGImageSourceCreateWithURL(earth as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: width,
              ] as CFDictionary),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }

    /// Without readable borders the globe is drawn without them. The land is the app's own unless another is given.
    init(earth: URL, borders: URL? = nil, land: URL? = nil, widestGlobe: CGFloat, format: MTLPixelFormat = .bgr10a2Unorm, style: Style = Style(), isLighter: Bool = false) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw SetupError(description: "This Mac has no Metal device") }
        self.device = device
        var message = [CChar](repeating: 0, count: 512)
        guard let renderer = salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(),
                                                  UInt64(format.rawValue), &message, message.count)
        else { throw SetupError(description: String(cString: message)) }
        self.renderer = renderer

        let lines = borders.flatMap { try? Data(contentsOf: $0) } ?? Data()
        hasBorders = lines.withUnsafeBytes { salt_renderer_set_borders(renderer, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }

        // One texel per pixel at the middle of the globe is enough, and saves memory on small screens.
        let full = min(max(Int(widestGlobe * .pi), 4096), 8192)
        (width, self.isLighter) = (isLighter ? full / 2 : full, isLighter)
        self.earth = earth
        self.style = style
        hasLights = style.showsLights
        if hasLights, !Self.loadLights(earth, width, Handle(renderer: renderer)) { throw SetupError(description: "The Black Marble image could not be read") }
        // Half the size of the whole lights. Without a readable map the globe is all sea.
        let rings = (try? Data(contentsOf: land ?? App.land)) ?? Data()
        hasLand = rings.withUnsafeBytes {
            salt_renderer_set_land(renderer, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, UInt32(full / 2), UInt32(full / 4))
        }
    }

    deinit { salt_renderer_destroy(renderer) }

    private func frame(_ moment: Engine.Moment, _ store: FieldStore, _ second: FieldStore?, _ layout: Layout, height: CGFloat, scale: CGFloat, origin: CGPoint = .zero, style other: Style? = nil,
                       _ draw: (UnsafePointer<SaltFrame>) -> Void) {
        var f = SaltFrame()
        let style = other ?? style
        f.scaleTop = moment.top ?? 0
        f.centerX = Float((layout.center.x - origin.x) * scale)
        f.centerY = Float((height - (layout.center.y - origin.y)) * scale)
        f.radius = Float(layout.radius * scale)
        f.centerLongitude = Float(moment.longitude.truncatingRemainder(dividingBy: 360))
        f.centerLatitude = moment.view.map { Float($0.latitude(from: style.tilt)) } ?? style.tilt.latitude
        f.zoom = Float(moment.view?.zoom ?? 1)
        f.style = style.core(layers: second == nil ? 1 : 2)
        f.globe = style.globe.core
        f.page = style.theme.page
        f.borderWidth = showsBorders ? Float(0.6 * scale) : 0
        f.saltOpacity = Float(moment.saltOpacity)
        if let sun = moment.sun { (f.hasSun, f.sunLongitude, f.sunLatitude) = (true, Float(sun.longitude), Float(sun.latitude)) }
        let fields = fill(&f, moment, store, moment.path)
        guard let second else { return withExtendedLifetime((fields, moment)) { draw(&f) } }
        var other = SaltFrame()
        let others = fill(&other, moment, second, moment.secondPath)
        withExtendedLifetime((fields, others, moment)) {
            withUnsafePointer(to: &other) { f.second = $0; draw(&f) }
        }
    }

    /// Points the frame at one layer's fields and movement. They must be kept until the frame is drawn.
    private func fill(_ f: inout SaltFrame, _ moment: Engine.Moment, _ store: FieldStore, _ path: Engine.Path?) -> [NSData] {
        f.layer = store.species.core
        guard let pair = moment.pair else { return [] }
        let window = moment.window ?? FieldWindow(newest: pair.b)
        guard let a = store.field(window.id(pair.a)), let b = store.field(window.id(pair.b)) else { return [] }
        f.mix = Float(pair.mix)
        f.idA = window.id(pair.a).number
        f.idB = window.id(pair.b).number
        f.idMotion = window.pair(pair.a).number
        f.idBefore = window.pair(pair.a.advanced(by: -1)).number
        f.idAfter = window.pair(pair.b).number
        f.fieldA = a.bytes.assumingMemoryBound(to: UInt16.self)
        f.fieldB = b.bytes.assumingMemoryBound(to: UInt16.self)
        f.motion = path?.across?.bytes.assumingMemoryBound(to: UInt16.self)
        f.motionBefore = path?.before?.bytes.assumingMemoryBound(to: UInt16.self)
        f.motionAfter = path?.after?.bytes.assumingMemoryBound(to: UInt16.self)
        return [a, b]
    }

    func present(_ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout, in box: CGRect, scale: CGFloat, drawable: CAMetalDrawable) {
        frame(moment, store, second, layout, height: box.height, scale: scale, origin: box.origin) {
            salt_renderer_present(renderer, Unmanaged.passUnretained(drawable as AnyObject).toOpaque(), $0)
        }
    }

    /// The same picture as present gives, finished, for a layer that shows it without a drawable.
    func still(_ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout, in box: CGRect, scale: CGFloat, size: CGSize) -> IOSurface? {
        let w = Int(size.width), h = Int(size.height), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgr10a2Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        guard let surface = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .bytesPerRow: (w * 4 + 255) / 256 * 256, .pixelFormat: kCVPixelFormatType_ARGB2101010LEPacked]),
              let texture = device.makeTexture(descriptor: d, iosurface: surface, plane: 0) else { return nil }
        // Without it macOS would take the colors for the screen's own.
        if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() { surface.setAttachment(space, forKey: kIOSurfaceColorSpace as String) }
        frame(moment, store, second, layout, height: box.height, scale: scale, origin: box.origin) {
            salt_renderer_draw(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), $0)
        }
        return surface
    }

    /// A pane in points from the top left of a screen of this size.
    struct Pane: Equatable {
        var box: CGRect, screen: CGSize, scale: CGFloat = 2, corner: CGFloat = 16, strength: Float, isLight = false, lamp = Pane.unlit
        /// Too far from the rim to brighten it.
        static let unlit = CGPoint(x: -9999, y: -9999)
    }

    /// The same globe in the look that suits the window under the glass. The city lights are there only while the desktop shows them.
    func styleBehindGlass(isLight: Bool) -> Style {
        var seen = style
        seen.theme = isLight ? .day : .night
        if seen.globe == .lights, isLight || !hasLights { seen.globe = .dark }
        return seen
    }

    /// Makes its shaders, so that no frame waits for one.
    func prepare(_ style: Style) {
        glassStyle = style
        salt_renderer_prepare(renderer, style.core(layers: 1).look, style.globe.core, readiesSun)
    }

    private func glass(_ moment: Engine.Moment, _ store: FieldStore, _ second: FieldStore?, _ layout: Layout, _ pane: Pane,
                       _ draw: (UnsafePointer<SaltFrame>, UnsafePointer<SaltGlass>) -> Void) {
        var g = SaltGlass(x: Float(pane.box.minX), y: Float(pane.box.minY), width: Float(pane.box.width), height: Float(pane.box.height),
                          screenWidth: Float(pane.screen.width), screenHeight: Float(pane.screen.height), corner: Float(pane.corner), detail: Float(pane.scale),
                          strength: pane.strength * Float(moment.view?.opacity ?? 1), lampX: Float(pane.lamp.x), lampY: Float(pane.lamp.y))
        frame(moment, store, second, layout, height: pane.screen.height, scale: pane.scale, style: styleBehindGlass(isLight: pane.isLight)) { draw($0, &g) }
    }

    func present(_ pane: Pane, _ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout, drawable: CAMetalDrawable) {
        glass(moment, store, second, layout, pane) {
            salt_renderer_present_glass(renderer, Unmanaged.passUnretained(drawable as AnyObject).toOpaque(), $0, $1)
        }
    }

    /// The glass alone, as blue, green, red and alpha. Not an image, because an image has no light without alpha.
    func pixels(_ pane: Pane, _ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout) -> [UInt8] {
        let w = Int(pane.box.width * pane.scale), h = Int(pane.box.height * pane.scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let texture = device.makeTexture(descriptor: d) else { return bytes }
        glass(moment, store, second, layout, pane) {
            salt_renderer_draw_glass(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), $0, $1)
        }
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return bytes
    }

    /// Same picture as the desktop, as an image. Used to check the look without screen recording.
    func snapshot(_ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout, size: CGSize, scale: CGFloat, detail: CGFloat = 1, labels: CALayer?) -> CGImage? {
        if detail < 1 {
            // The globe alone with less detail, then the words over it with all of theirs.
            guard let globe = snapshot(moment, store: store, second: second, layout: layout, size: size, scale: scale * detail, labels: nil),
                  let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            context.interpolationQuality = .low   // between the four pixels around, as on the desktop
            context.scaleBy(x: scale, y: scale)
            context.draw(globe, in: CGRect(origin: .zero, size: size))
            labels?.render(in: context)
            return context.makeImage()
        }
        let w = Int(size.width * scale), h = Int(size.height * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        frame(moment, store, second, layout, height: size.height, scale: scale) {
            salt_renderer_draw(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), $0)
        }
        texture.getBytes(context.data!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        context.scaleBy(x: scale, y: scale)
        labels?.render(in: context)
        return context.makeImage()
    }
}
