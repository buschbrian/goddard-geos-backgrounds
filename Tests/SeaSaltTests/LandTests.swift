import Foundation
import SaltCore
import Testing
@testable import SeaSaltBackground

private let file = URL(filePath: "Resources/land-50m.bin"), earth = URL(filePath: "Resources/black-marble-2016.jpg")

private func landMap(_ bytes: [UInt8], _ width: Int, _ height: Int) -> [UInt8]? {
    var map = [UInt8](repeating: 7, count: width * height)
    return salt_land_map(bytes, bytes.count, UInt32(width), UInt32(height), &map) ? map : nil
}

/// A file of these rings, each a list of longitude and latitude in degrees.
private func rings(_ all: [[(Double, Double)]]) -> [UInt8] {
    let gap = (Int16.min, Int16.min)
    var pairs: [(Int16, Int16)] = [gap]
    for ring in all {
        for point in ring + [ring[0]] { pairs.append((Int16(point.0 * 180), Int16(point.1 * 180))) }
        pairs.append(gap)
    }
    var bytes: [UInt8] = []
    for value in pairs.flatMap({ [$0.0, $0.1] }) { bytes += [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)] }
    return bytes
}

/// The size of the map for a picture 7344 wide.
private let width = 3672, height = 1836

private func land(_ map: [UInt8], _ latitude: Double, _ longitude: Double) -> Int {
    Int(map[min(Int((90 - latitude) / 180 * Double(height)), height - 1) * width + min(Int((longitude + 180) / 360 * Double(width)), width - 1)])
}

@Test func knownPlacesAreLandOrWater() throws {
    let map = try #require(landMap([UInt8](try Data(contentsOf: file)), width, height))
    let water: [(String, Double, Double)] = [
        ("Strait of Juan de Fuca", 48.25, -124.0), ("Puget Sound", 47.7, -122.5), ("Strait of Georgia", 49.25, -123.6),
        ("Caspian Sea", 42, 50.5), ("Lake Superior", 47.5, -87), ("Lake Michigan", 44, -87), ("Great Salt Lake", 41.15, -112.6), ("Lake Victoria", -1, 33),
        ("Hudson Bay", 60, -85), ("Pacific off Oregon", 44, -126), ("North Pole", 89.9, 0), ("west of Fiji", -17, 176.5), ("east of Fiji", -17.5, -179),
    ]
    let dry: [(String, Double, Double)] = [
        ("Oregon forest", 43.5, -122.5), ("British Columbia forest", 53, -125), ("Quebec forest", 50, -72), ("Seattle", 47.6, -122.25),
        ("Millcreek", 40.69, -111.85), ("Auckland", -36.95, 174.85), ("London", 51.5, -0.12), ("Tokyo", 35.68, 139.6), ("Sahara", 23, 10),
        ("South Pole", -89.9, 0), ("Antarctica at 180", -85, 179.99), ("Antarctica at -180", -85, -179.99), ("Greenland", 72, -40),
        ("Viti Levu, Fiji", -17.8, 178.0), ("Vanua Levu, Fiji", -16.6, 179.3), ("Taveuni, east of 180", -16.85, -179.98), ("Chukotka past 180", 67, -175),
    ]
    for (name, latitude, longitude) in water { #expect(land(map, latitude, longitude) < 64, "\(name)") }
    for (name, latitude, longitude) in dry { #expect(land(map, latitude, longitude) > 192, "\(name)") }
}

@Test func landCoversAboutAsMuchAsOnEarth() throws {
    let map = try #require(landMap([UInt8](try Data(contentsOf: file)), width, height))
    var covered = 0.0, all = 0.0
    for y in 0..<height {
        let area = cos((0.5 - (Double(y) + 0.5) / Double(height)) * .pi)
        covered += area * Double(map[y * width..<(y + 1) * width].reduce(0) { $0 + Int($1) }) / 255
        all += area * Double(width)
    }
    #expect(covered / all > 0.285 && covered / all < 0.295, "\(covered / all)")
}

/// Borders run on land or through lakes and rivers, so nearly every point of them is on the map's land.
@Test func theBordersRunOnTheLand() throws {
    let map = try #require(landMap([UInt8](try Data(contentsOf: file)), width, height))
    let bytes = [UInt8](try Data(contentsOf: URL(filePath: "Resources/borders-50m.bin")))
    let values = stride(from: 0, to: bytes.count, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
    let points = stride(from: 0, to: values.count, by: 2).filter { values[$0] != .min }.map { (Double(values[$0 + 1]) / 180, Double(values[$0]) / 180) }
    let share = Double(points.filter { land(map, $0.0, $0.1) >= 128 }.count) / Double(points.count)
    #expect(share > 0.96, "\(share) of \(points.count)")
}

/// Each texel holds the share of its own area, with holes, and out to both edges and the South Pole.
@Test func theCoverIsExact() throws {
    // Texels of 10 degrees.
    let box: [(Double, Double)] = [(-95.0, 12.5), (-72.5, 12.5), (-72.5, 35), (-95, 35)], hole: [(Double, Double)] = [(-87.5, 22.5), (-87.5, 27.5), (-82.5, 27.5), (-82.5, 22.5)]
    let far: [(Double, Double)] = [(177.5, -90), (180.0, -90), (180, -75), (177.5, -75)], near: [(Double, Double)] = [(-180.0, -90), (-175, -90), (-175, -75), (-180, -75)]
    let slant: [(Double, Double)] = [(0.0, 0.0), (30, 0), (0, 30)]
    let map = try #require(landMap(rings([box, hole, far, near, slant]), 36, 18))
    func share(_ x: Int, _ y: Int) -> Double { Double(map[y * 36 + x]) / 255 }
    var expected = [Double](repeating: 0, count: 36 * 18)
    func add(_ west: Double, _ east: Double, _ south: Double, _ north: Double, _ sign: Double) {
        for y in 0..<18 { for x in 0..<36 {
            let w = -180 + 10 * Double(x), n = 90 - 10 * Double(y)
            expected[y * 36 + x] += sign * max(0, min(east, w + 10) - max(west, w)) * max(0, min(north, n) - max(south, n - 10)) / 100
        } }
    }
    add(-95, -72.5, 12.5, 35, 1)
    add(-87.5, -82.5, 22.5, 27.5, -1)
    add(177.5, 180, -90, -75, 1)
    add(-180, -175, -90, -75, 1)
    // The slanted edge halves the texels it runs through, corner to corner.
    for row in 0..<3 { for column in 0..<3 where column + row <= 2 { expected[(8 - row) * 36 + 18 + column] = column + row == 2 ? 0.5 : 1 } }
    for y in 0..<18 { for x in 0..<36 { #expect(abs(share(x, y) - expected[y * 36 + x]) <= 1.0 / 255, "\(x) \(y)") } }
}

@MainActor @Test func aBadLandFileIsRefused() throws {
    let whole = try Data(contentsOf: file), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var outside = whole, open = whole
    outside.replaceSubrange(4..<6, with: [0xFF, 0x7F])
    open.replaceSubrange(4..<6, with: [UInt8(whole[4] ^ 1), whole[5]])
    let short = Data(rings([[(0, 0), (1, 0)]]))
    let bad: [Data] = [Data(), Data([0, 0x80]), whole.prefix(whole.count - 4), whole.prefix(1001), Data(whole.dropFirst(4)), outside, open, short, Data("<html>not found, sorry</html>".utf8)]
    for (i, data) in bad.enumerated() {
        #expect(landMap([UInt8](data), 64, 32) == nil, "\(i)")
        let place = folder.appending(path: "\(i)")
        try data.write(to: place)
        #expect(try !Painter(earth: earth, land: place, widestGlobe: 200).hasLand, "\(i)")
    }
    #expect(try !Painter(earth: earth, land: folder.appending(path: "missing"), widestGlobe: 200).hasLand)
    #expect(try Painter(earth: earth, widestGlobe: 200).hasLand)
}

/// The globe on screen takes its land from the map, the right way round.
@MainActor @Test func theGlobeShowsTheLandWhereItIs() throws {
    let size = CGSize(width: 1200, height: 1200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    let painter = try Painter(earth: earth, widestGlobe: 1200, format: .bgra8Unorm)
    painter.style = Style(theme: .day, globe: .dark, tilt: .north)
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let moment = Engine.Moment(phase: 0, window: nil, label: nil, longitude: -100, saltOpacity: 0, pair: nil, path: nil)
    let image = try #require(painter.snapshot(moment, store: try FieldStore(folder: folder), layout: layout, size: size, scale: 1, labels: nil))
    let pixels = [UInt8](image.dataProvider!.data! as Data)
    /// Red of the pixel at a place, seen with 100 W in the middle and the tilt north, 30 degrees. The camera is 6 Earth radii away.
    func red(_ latitude: Double, _ longitude: Double) -> Int {
        let lat = latitude * .pi / 180, lon = (longitude + 100) * .pi / 180, t = 30 * Double.pi / 180
        let g = (x: cos(lat) * sin(lon), y: sin(lat), z: cos(lat) * cos(lon))
        let n = (x: g.x, y: g.y * cos(t) - g.z * sin(t), z: g.y * sin(t) + g.z * cos(t)), away = Double(layout.radius) * 35.0.squareRoot() / (6 - n.z)
        let x = Int(Double(layout.center.x) + n.x * away), y = Int(Double(size.height - layout.center.y) - n.y * away)
        return Int(pixels[(y * 1200 + x) * 4 + 2])
    }
    let sea = red(35, -135), ground = red(38.5, -98.5)
    #expect(ground - sea > 15)
    for (latitude, longitude) in [(43.5, -122.5), (53.0, -125.0), (50.0, -72.0)] { #expect(abs(red(latitude, longitude) - ground) < 8, "forest \(latitude)") }
    for (latitude, longitude) in [(47.5, -87.0), (60.0, -85.0), (25.0, -90.0)] { #expect(abs(red(latitude, longitude) - sea) < 8, "water \(latitude)") }
}

/// On the dark themes every layer leaves the coast in sight: darker as far as the color covers it, and nothing else changes.
@MainActor @Test func everyLayerLeavesTheCoastInSight() throws {
    let size = CGSize(width: 1200, height: 1200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    // City lights need no land map, so without one the picture is the same but for the lines.
    let painter = try Painter(earth: earth, widestGlobe: 1200, format: .bgra8Unorm), bare = try Painter(earth: earth, land: folder, widestGlobe: 1200, format: .bgra8Unorm)
    let sight = Sight(center: layout.center, radius: layout.radius, longitude: 0, latitude: Double(Style().tilt.latitude), zoom: 1)
    /// The green of the pixels within that many of a place.
    func greens(_ pixels: [UInt8], _ latitude: Double, _ longitude: Double, reach: Int) -> [Int] {
        let at = sight.see(NaturalEvent.point(latitude: latitude, longitude: longitude))!.point, x = Int(at.x), y = Int(size.height - at.y)
        return (y - reach...y + reach).flatMap { row in (x - reach...x + reach).map { Int(pixels[(row * 1200 + $0) * 4 + 1]) } }
    }
    for species in Species.allCases {
        let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
        let full = ModelStep(index: 10_000, offset: species.timeOffset), clear = full.advanced(by: 1), faint = full.advanced(by: 2)
        for (time, value) in [(full, species.top), (clear, species.bottom), (faint, salt_scale_value(species.core, 0.25))] {
            try store.save([Float16](repeating: Float16(value), count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: time)
        }
        func picture(_ painter: Painter, _ time: ModelStep) throws -> [UInt8] {
            let moment = Engine.Moment(species: species, phase: 0, longitude: 0, saltOpacity: 1, pair: (time, time, 0))
            return [UInt8](try #require(painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)).dataProvider!.data! as Data)
        }
        for theme in [Theme.night, .dusk] {
            painter.style = Style(theme: theme)
            bare.style = painter.style
            let with = try picture(painter, full), without = try picture(bare, full)
            // Senegal, the Ivory Coast, Angola and the Cape.
            for (latitude, longitude) in [(14.7, -17.5), (5.1, -4.0), (-12.5, 13.5), (-34.0, 18.4)] {
                let line = greens(with, latitude, longitude, reach: 6).min()!, color = greens(without, latitude, longitude, reach: 6).min()!
                #expect(Double(line) < 0.65 * Double(color), "\(theme) \(species) \(latitude): \(line) in \(color)")
            }
            for (latitude, longitude) in [(23.0, 10.0), (-20.0, -10.0)] { #expect(greens(with, latitude, longitude, reach: 12) == greens(without, latitude, longitude, reach: 12)) }
            #expect(zip(with, without).allSatisfy { $0 <= $1 })
            #expect(try picture(painter, clear) == picture(bare, clear), "\(theme) \(species): a line where no color hides the land")
            // A quarter of the way up the scale too the line stands 10 steps of lightness below the color, where there are 10 to take.
            let thin = try picture(painter, faint), thinBare = try picture(bare, faint)
            for (latitude, longitude) in [(14.7, -17.5), (5.1, -4.0), (-12.5, 13.5), (-34.0, 18.4)] {
                let at = sight.see(NaturalEvent.point(latitude: latitude, longitude: longitude))!.point
                let lines = (-6...6).flatMap { y in (-6...6).map { x in ((Int(size.height - at.y) + y) * 1200 + Int(at.x) + x) * 4 } }.map { i in
                    (color: lab((0..<3).map { Double(thinBare[i + $0]) })[0], line: lab((0..<3).map { Double(thin[i + $0]) })[0])
                }
                let gap = lines.map { $0.color - $0.line }.max()!, color = lines.map(\.color).max()!
                #expect(gap > min(10, 0.5 * color), "\(theme) \(species) \(latitude): \(gap) below \(color)")
            }
        }
    }
}

/// The meridians meet at the poles and a pixel there spans many. There is only sea at one and land at the other, so no shore is drawn.
@MainActor @Test func noShoreIsDrawnAtThePoles() throws {
    let size = CGSize(width: 1200, height: 1200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let painter = try Painter(earth: earth, widestGlobe: 2400, format: .bgra8Unorm), bare = try Painter(earth: earth, land: folder, widestGlobe: 2400, format: .bgra8Unorm)
    for species in [Species.allAerosols, .salt] {
        let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName)), time = ModelStep(index: 10_000, offset: species.timeOffset)
        try store.save([Float16](repeating: Float16(species.top), count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: time)
        for (tilt, pole) in [(Tilt.arctic, 90.0), (.antarctic, -90)] {
            painter.style = Style(tilt: tilt)
            bare.style = painter.style
            for (scale, longitude) in [(1, 0.0), (1, 77), (2, 0), (2, 45), (2, 163.3)] {
                func picture(_ painter: Painter) throws -> [UInt8] {
                    let moment = Engine.Moment(species: species, phase: 0, longitude: longitude, saltOpacity: 1, pair: (time, time, 0))
                    return [UInt8](try #require(painter.snapshot(moment, store: store, layout: layout, size: size, scale: CGFloat(scale), labels: nil)).dataProvider!.data! as Data)
                }
                let with = try picture(painter), without = try picture(bare), wide = 1200 * scale
                let at = Sight(center: layout.center, radius: layout.radius, longitude: longitude, latitude: Double(tilt.latitude), zoom: 1).see(NaturalEvent.point(latitude: pole, longitude: 0))!.point
                let x = Int(at.x) * scale, y = Int(size.height - at.y) * scale, reach = 20 * scale
                let most = (y - reach...y + reach).flatMap { row in (x - reach...x + reach).flatMap { column in (0..<3).map { (row * wide + column) * 4 + $0 } } }
                    .map { abs(Int(with[$0]) - Int(without[$0])) }.max()!
                #expect(most <= 2, "\(species) \(tilt) at \(longitude), scale \(scale): \(most)")
            }
        }
    }
}
