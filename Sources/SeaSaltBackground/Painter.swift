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
    var style = Style()

    init(earth: URL, widestGlobe: CGFloat, format: MTLPixelFormat = .bgr10a2Unorm) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw SetupError(description: "This Mac has no Metal device") }
        self.device = device
        var message = [CChar](repeating: 0, count: 512)
        guard let renderer = salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(),
                                                  UInt64(format.rawValue), &message, message.count)
        else { throw SetupError(description: String(cString: message)) }
        self.renderer = renderer

        // One texel per pixel at the middle of the globe is enough, and saves memory on small screens.
        let width = min(max(Int(widestGlobe * .pi), 4096), 8192)
        guard let source = CGImageSourceCreateWithURL(earth as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: width,
              ] as CFDictionary),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw SetupError(description: "The Black Marble image could not be read") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard salt_renderer_set_earth(renderer, context.data!.assumingMemoryBound(to: UInt8.self),
                                      UInt32(image.width), UInt32(image.height))
        else { throw SetupError(description: "The Black Marble image did not load on the GPU") }
    }

    deinit { salt_renderer_destroy(renderer) }

    private func frame(_ moment: Engine.Moment, _ store: FieldStore, _ second: FieldStore?, _ layout: Layout, height: CGFloat, scale: CGFloat, origin: CGPoint = .zero,
                       _ draw: (UnsafePointer<SaltFrame>) -> Void) {
        var f = SaltFrame()
        f.scaleTop = moment.top ?? 0
        f.centerX = Float((layout.center.x - origin.x) * scale)
        f.centerY = Float((height - (layout.center.y - origin.y)) * scale)
        f.radius = Float(layout.radius * scale)
        f.centerLongitude = Float(moment.longitude.truncatingRemainder(dividingBy: 360))
        f.centerLatitude = style.tilt.latitude
        f.style = style.core(layers: second == nil ? 1 : 2)
        f.globe = style.globe.core
        f.page = style.theme.page
        f.saltOpacity = Float(moment.saltOpacity)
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

    func present(_ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout, on layer: CAMetalLayer, at time: CFTimeInterval) {
        guard let drawable = layer.nextDrawable() else { return }
        frame(moment, store, second, layout, height: layer.bounds.height, scale: layer.contentsScale, origin: layer.frame.origin) {
            salt_renderer_present(renderer, Unmanaged.passUnretained(drawable as AnyObject).toOpaque(), $0, time)
        }
    }

    /// Same picture as the desktop, as an image. Used to check the look without screen recording.
    func snapshot(_ moment: Engine.Moment, store: FieldStore, second: FieldStore? = nil, layout: Layout, size: CGSize, scale: CGFloat, labels: CALayer?) -> CGImage? {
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
