import Foundation
import Metal
import SaltCore
import Testing
@testable import SeaSaltBackground

private let file = URL(filePath: "Resources/borders-50m.bin"), earth = URL(filePath: "Resources/black-marble-2016.jpg")
private let size = CGSize(width: 1200, height: 1200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))

/// The empty globe with this longitude in the middle, as bytes of four to the pixel.
@MainActor private func picture(_ painter: Painter, longitude: Double) throws -> [UInt8] {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let moment = Engine.Moment(phase: 0, window: nil, label: nil, longitude: longitude, saltOpacity: 0, pair: nil, path: nil)
    let image = try #require(painter.snapshot(moment, store: try FieldStore(folder: folder), layout: layout, size: size, scale: 1, labels: nil))
    return [UInt8](image.dataProvider!.data! as Data)
}

/// Pixels that differ near a place, seen from this longitude. The camera is 6 Earth radii away, as in the shader.
private func changed(_ a: [UInt8], _ b: [UInt8], latitude: Double, east: Double, tilt: Double, reach: Int) -> Int {
    let lat = latitude * .pi / 180, lon = east * .pi / 180, t = tilt * .pi / 180
    let g = (x: cos(lat) * sin(lon), y: sin(lat), z: cos(lat) * cos(lon))
    let n = (x: g.x, y: g.y * cos(t) - g.z * sin(t), z: g.y * sin(t) + g.z * cos(t)), away = Double(layout.radius) * 35.0.squareRoot() / (6 - n.z)
    let x = Int(Double(layout.center.x) + n.x * away), y = Int(Double(size.height - layout.center.y) - n.y * away), width = Int(size.width)
    var count = 0
    for row in y - reach...y + reach { for column in x - reach...x + reach where a[(row * width + column) * 4..<(row * width + column) * 4 + 4] != b[(row * width + column) * 4..<(row * width + column) * 4 + 4] { count += 1 } }
    return count
}

@Test func theBorderFileIsWhole() throws {
    let bytes = [UInt8](try Data(contentsOf: file))
    let points = stride(from: 0, to: bytes.count, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
    let pairs = stride(from: 0, to: points.count, by: 2).map { (points[$0], points[$0 + 1]) }
    let breaks = pairs.indices.filter { pairs[$0].0 == .min }
    #expect(breaks.count - 1 == 473 && breaks.first == 0 && breaks.last == pairs.count - 1)
    #expect(zip(breaks, breaks.dropFirst()).allSatisfy { $1 - $0 > 2 }, "every line has two points or more")
}

@MainActor @Test func bordersAreWhereTheyShouldBe() throws {
    let painter = try Painter(earth: earth, borders: file, widestGlobe: 1200, format: .bgra8Unorm)
    #expect(painter.hasBorders)
    for theme in [Theme.night, .day] {
        painter.style = Style(theme: theme, globe: .dark, tilt: .north)
        for turn in [-100.0, 100] {
            painter.showsBorders = true
            let with = try picture(painter, longitude: turn)
            painter.showsBorders = false
            let without = try picture(painter, longitude: turn)
            let there = changed(with, without, latitude: 49, east: -100 - turn, tilt: 30, reach: 5)
            if turn < 0 {
                // The 49th parallel at 100 W crosses the box from side to side.
                #expect(there >= 11 && there <= 33, "\(there)")
                // And at 110 W, halfway along the straight stretch, where one line from end to end would pass 90 km to the north.
                let middle = changed(with, without, latitude: 49, east: -10, tilt: 30, reach: 5)
                #expect(middle >= 11 && middle <= 33, "\(middle)")
                // The middle of Kansas has none.
                #expect(changed(with, without, latitude: 38.5, east: 1.5, tilt: 30, reach: 5) == 0)
            } else {
                // On the far side it would fall on the Arctic Ocean, if it were not hidden.
                #expect(with != without && there == 0, "\(there)")
            }
        }
        // Mid-Pacific from the equator: no country meets another in the middle, and nothing shows through from Africa behind.
        painter.style.tilt = .equator
        painter.showsBorders = true
        let with = try picture(painter, longitude: -160)
        painter.showsBorders = false
        #expect(changed(with, try picture(painter, longitude: -160), latitude: 0, east: 0, tilt: 0, reach: 250) == 0)
    }
}

@MainActor @Test func bordersTurnedOffLeaveNoTrace() throws {
    let bare = try Painter(earth: earth, widestGlobe: 1200, format: .bgra8Unorm), painter = try Painter(earth: earth, borders: file, widestGlobe: 1200, format: .bgra8Unorm)
    #expect(!bare.hasBorders && painter.hasBorders)
    let with = try picture(painter, longitude: 20)
    painter.showsBorders = false
    let off = try picture(painter, longitude: 20), none = try picture(bare, longitude: 20)
    #expect(off == none && with != none)
    // Under three tenths of the way to the line's color at most, also where lines meet.
    #expect(zip(with, none).allSatisfy { abs(Int($0) - Int($1)) <= 72 })
}

@MainActor @Test func aBadBorderFileIsRefused() throws {
    let whole = try Data(contentsOf: file), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var outside = whole
    outside.replaceSubrange(4..<6, with: [0xFF, 0x7F])
    let bad: [Data] = [Data(), Data([0, 0x80]), whole.prefix(whole.count - 4), whole.prefix(1001), Data(whole.dropFirst(4)), outside, Data("<html>not found, sorry</html>".utf8)]
    for (i, data) in bad.enumerated() {
        let place = folder.appending(path: "\(i)")
        try data.write(to: place)
        #expect(try !Painter(earth: earth, borders: place, widestGlobe: 200).hasBorders, "\(i)")
    }
    #expect(try !Painter(earth: earth, borders: folder.appending(path: "missing"), widestGlobe: 200).hasBorders)
    #expect(try Painter(earth: earth, borders: file, widestGlobe: 200).hasBorders, "the good one, in the desktop's own pixel format")
}

/// GPU time of a frame at 3600 by 2338 with and without borders: BORDERS_COST=1 ./test.sh --filter whatBordersCost
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["BORDERS_COST"] != nil)) func whatBordersCost() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    var message = [CChar](repeating: 0, count: 512)
    let renderer = try #require(salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(), UInt64(MTLPixelFormat.bgra8Unorm.rawValue), &message, 512))
    defer { salt_renderer_destroy(renderer) }
    #expect(salt_renderer_set_lights(renderer, [UInt8](repeating: 20, count: 4096 * 2048 * 4), 4096, 2048))
    let rings = [UInt8](try Data(contentsOf: URL(filePath: "Resources/land-50m.bin")))
    #expect(salt_renderer_set_land(renderer, rings, rings.count, 2048, 1024))
    let lines = [UInt8](try Data(contentsOf: file))
    #expect(salt_renderer_set_borders(renderer, lines, lines.count))
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 3600, height: 2338, mipmapped: false)
    d.usage = .renderTarget
    d.storageMode = .private
    let texture = try #require(device.makeTexture(descriptor: d)), cells = [Float16](repeating: 0.1, count: Int(SALT_CELLS))
    var times: [[Double]] = [[], []]
    cells.withUnsafeBytes { raw in
        var frame = SaltFrame()
        (frame.centerX, frame.centerY, frame.radius, frame.saltOpacity) = (1800, 1169, 1035, 1)
        frame.fieldA = raw.bindMemory(to: UInt16.self).baseAddress
        (frame.fieldB, frame.idA, frame.idB, frame.centerLatitude) = (frame.fieldA, 1, 2, 30)
        for i in 0..<800 {
            frame.centerLongitude = Float(i / 2)
            frame.borderWidth = i % 2 == 0 ? 0 : 1.2
            // Waits for the GPU, so this is its time and a constant part for the round trip.
            let time = ContinuousClock().measure { salt_renderer_draw(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), &frame) }
            if i >= 100 { times[i % 2].append(Double(time.components.attoseconds) / 1e15) }
        }
    }
    let middle = times.map { $0.sorted()[$0.count / 2] }
    print("BORDERS COST: \(middle[0]) ms without, \(middle[1]) ms with, median of \(times[0].count)")
}
