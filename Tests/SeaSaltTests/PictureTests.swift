import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import SaltCore
import Testing
import UniformTypeIdentifiers
@testable import SeaSaltBackground

/// What NASA's map server sends, made here: its list of times and its pictures.
enum FakeGIBS {
    static let size = (columns: 36, rows: 18)
    static func times(_ ranges: [ClosedRange<Int>]) -> Data {
        func name(_ half: Int) -> String { Date(timeIntervalSince1970: Double(half) * 1800).formatted(.iso8601) }
        return Data("<Domains><DimensionDomain><Domain>\(ranges.map { "\(name($0.lowerBound))/\(name($0.upperBound))/PT30M" }.joined(separator: ","))</Domain><Size>\(ranges.count)</Size></DimensionDomain></Domains>".utf8)
    }
    /// Straight RGBA, 90N first. The color of each pixel by column and row.
    static func picture(columns: Int = size.columns, rows: Int = size.rows, _ color: (Int, Int) -> [UInt8]) -> Data {
        let bytes = Data((0..<rows).flatMap { y in (0..<columns).flatMap { color($0, y) } }), out = NSMutableData()
        let image = CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: CGDataProvider(data: bytes as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let file = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, image, nil)
        CGImageDestinationFinalize(file)
        return out as Data
    }
    /// One color everywhere. Swift 6.4.4's optimizer takes two closures that each return another constant for one, so the color is passed in.
    static func flat(_ color: [UInt8]) -> Data { picture { _, _ in color } }
    static let clear: [UInt8] = [0, 0, 0, 0]
    /// The faintest snow.
    static let light: [UInt8] = [0xB1, 0xFA, 0xEE, 255]
    static func rate(_ color: [UInt8]) -> Float { salt_picture_rate(color[0], color[1], color[2]) }
}

private let step = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T13:30:00Z")!)!
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/\(name)")) }
private func values(_ field: Data) -> [Float] { field.withUnsafeBytes { $0.bindMemory(to: Float16.self).map { Float($0) } } }

/// Every color of NASA's table, with the two ends of its range.
private func table(_ xml: Data) -> [(color: [UInt8], low: Double, high: Double)] {
    String(decoding: xml, as: UTF8.self).matches(of: #/<ColorMapEntry rgb="(\d+),(\d+),(\d+)" transparent="false" sourceValue="\[([\d.]+),([\d.]+|\+INF)\)"/#).map {
        ([UInt8($0.1)!, UInt8($0.2)!, UInt8($0.3)!], Double($0.4)!, Double($0.5) ?? .infinity)
    }
}
/// The app's own table says for each of them the geometric middle of its range, or its lower end where there is no other.
private func check(_ table: [(color: [UInt8], low: Double, high: Double)]) {
    #expect(table.count == 220 && Set(table.map(\.color)).count == 220 && table.map(\.low).min() == 0.1)
    for (color, low, high) in table {
        let rate = Double(salt_picture_rate(color[0], color[1], color[2])), middle = high.isFinite ? (low * high).squareRoot() : low
        #expect(abs(rate / middle - 1) < 0.001, "\(color): \(rate), not \(middle)")
        #expect(!high.isFinite || max(high / rate, rate / low) < 1.03, "within 3% of any rate in the range")
    }
}

@Test func everyColorOfNASAsTableHasItsRate() throws {
    check(table(try fixture("GPM_Precipitation_Rate.xml")))
    #expect(salt_picture_rate(0, 0, 0) < 0 && salt_picture_rate(191, 191, 191) < 0 && salt_picture_rate(0, 118, 79) < 0)
}

/// A picture NASA sent on January 1, 2027, for the half-hour from 15:00 UTC the day before. Another reader of PNG, in Python, gave the hash of its pixels.
@Test func aRealPictureIsReadByteForByte() throws {
    let png = try fixture("imerg-20261231T1500-720x360.png"), (image, bytes) = try #require(PictureFeed.pixels(png))
    #expect(image.width == 720 && image.height == 360 && image.bytesPerRow == 2880 && bytes.count == 720 * 360 * 4)
    #expect(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == "2298fca62fae9d448a2759063eb48c0e31dc8c73f9f65301b61cd24e44b671d0")
    let colors = Set(table(try fixture("GPM_Precipitation_Rate.xml")).map(\.color))
    var colored = 0
    for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] != 0 {
        colored += 1
        #expect(bytes[i + 3] == 255 && colors.contains(Array(bytes[i..<i + 3])))
    }
    #expect(colored == 16845)
    let field = values(try PictureFeed.field([png], columns: 720, rows: 360))
    #expect(field.max()! > 1 && field.max()! < 54 && field.filter { $0 > 0 }.count > 20_000)
}

@Test func aColorThatIsNotNASAsIsRefused() throws {
    func read(_ color: [UInt8]) throws { _ = try PictureFeed.field([FakeGIBS.picture { x, y in (x, y) == (30, 9) ? color : FakeGIBS.light }], columns: 36, rows: 18) }
    try read(FakeGIBS.light)
    try read(FakeGIBS.clear)
    // One step off, NASA's gray for no data, and a blend with the clear part.
    for other in [[0xB1, 0xFA, 0xEF, 255], [128, 128, 128, 255], [0xB1, 0xFA, 0xEE, 128]] as [[UInt8]] { #expect(throws: FeedError.self, "\(other)") { try read(other) } }
}

@Test func anEmptyCutOrWrongPictureIsRefused() throws {
    let good = FakeGIBS.flat(FakeGIBS.light)
    _ = try PictureFeed.field([good], columns: 36, rows: 18)
    for bad in [FakeGIBS.flat(FakeGIBS.clear), good.dropLast(20), good.dropLast(), Data("<ServiceException/>".utf8), FakeGIBS.picture(columns: 18, rows: 36) { _, _ in FakeGIBS.light }] {
        #expect(throws: FeedError.self) { try PictureFeed.field([good, bad], columns: 36, rows: 18) }
    }
}

/// Damage that leaves the beginning and the end as they were. Apple's reader opens the first with the rest blank.
@Test func aPictureDamagedInTheMiddleIsRefused() throws {
    let whole = try fixture("imerg-20261231T1500-720x360.png")
    #expect(PictureFeed.pixels(whole.prefix(20_000) + whole.suffix(12)) != nil, "so it takes more than opening it")
    var flipped = whole, longer = whole
    flipped[whole.count / 2] ^= 1
    longer.append(0)
    for bad in [whole.prefix(20_000) + whole.suffix(12), whole.prefix(20_000) + whole.dropFirst(20_100), flipped, longer, whole.prefix(8), whole.prefix(30), Data()] {
        #expect(throws: FeedError.self) { try PictureFeed.field([bad], columns: 720, rows: 360) }
    }
    _ = try PictureFeed.field([whole], columns: 720, rows: 360)
}

/// One pixel of 10° from 0° to 10° east and north, in some of six pictures.
@Test func aFieldIsTheMeanOfWhatEachCellCovers() throws {
    let a = FakeGIBS.rate(FakeGIBS.light), snow = FakeGIBS.picture { x, y in (x, y) == (18, 8) ? FakeGIBS.light : FakeGIBS.clear }
    // In the last three the pixel to the west has the strongest rain there is, which counts as 53.1.
    let top: [UInt8] = [0x33, 0, 0, 255], both = FakeGIBS.picture { x, y in (x, y) == (18, 8) ? FakeGIBS.light : (x, y) == (17, 8) ? top : FakeGIBS.clear }
    #expect(abs(FakeGIBS.rate(top) - 53.088) < 0.001)
    let field = values(try PictureFeed.field([snow, snow, snow, both, both, both], columns: 36, rows: 18))
    func at(_ latitude: Double, _ longitude: Double) -> Float {
        let cell = GridCell(latitude: latitude, longitude: longitude)
        return field[cell.row * Int(SALT_COLUMNS) + cell.column]
    }
    func near(_ x: Float, _ y: Float) -> Bool { abs(x - y) <= max(y * 0.001, 1e-6) }
    #expect(near(at(5, 5), a), "inside the pixel, the mean of six alike")
    #expect(near(at(0, 5), a / 2) && near(at(10, 5), a / 2), "half of the cell on the equator is south of the pixel")
    #expect(near(at(5, -5), FakeGIBS.rate(top) / 2), "three of six")
    #expect(near(at(5, 0), a / 2 + FakeGIBS.rate(top) / 4), "half in each pixel")
    #expect(at(-5, 5) == 0 && at(5, 15) == 0 && at(15, 5) == 0 && at(5, -175) == 0)
    // Nothing is lost or made on the way, to the half precision of the fields.
    let sum = field.enumerated().reduce(0.0) { $0 + Double($1.element) }, cells = 10 / 0.3125 * 10 / 0.25
    #expect(abs(sum / (Double(a + FakeGIBS.rate(top) / 2) * cells) - 1) < 0.001)

    // Around the date line and at both poles, a field that is the same everywhere stays so.
    let even = values(try PictureFeed.field([FakeGIBS.flat(FakeGIBS.light)], columns: 36, rows: 18))
    #expect(even.allSatisfy { near($0, a) })
    let edge = values(try PictureFeed.field([FakeGIBS.picture { x, _ in x == 35 ? FakeGIBS.light : FakeGIBS.clear }], columns: 36, rows: 18))
    #expect(near(edge[360 * 1152], a / 2) && near(edge[360 * 1152 + 1151], a) && edge[360 * 1152 + 1] == 0)
    let north = values(try PictureFeed.field([FakeGIBS.picture { _, y in y == 0 ? FakeGIBS.light : FakeGIBS.clear }], columns: 36, rows: 18))
    #expect(near(north[720 * 1152], a) && north[0] == 0, "90N comes first in a picture and last in a field")
}

@Test func aFieldIsTheSameThreeHoursAsTheModels() throws {
    let halves = PictureFeed.halfHours(of: step).map { PictureFeed.picture(Date(timeIntervalSince1970: Double($0) * 1800)) }
    #expect(step.label == "31 Dec 2026  12:00–15:00 UTC" && Species.observedRain.timeOffset == Species.rain.timeOffset)
    #expect(halves.map { String($0.suffix(20)) } == ["12:00", "12:30", "13:00", "13:30", "14:00", "14:30"].map { "2026-12-31T\($0):00Z" })
    #expect(halves.allSatisfy { $0.contains("&WIDTH=3600&HEIGHT=1800&") && URL(string: $0) != nil })
}

@Test func theListOfTimesGivesTheWholeFields() throws {
    let first = PictureFeed.halfHours(of: step).lowerBound
    // Two whole fields, one half-hour missing in the next, one whole, and the next not finished.
    let catalog = try Catalog(times: String(decoding: FakeGIBS.times([first - 2...first + 13, first + 15...first + 27]), as: UTF8.self))
    #expect(catalog.first == step && catalog.newest == step.advanced(by: 3))
    for bad in ["", "<Domain></Domain>", "<Domain>2026-12-31T12:00:00Z/2026-12-31T15:00:00Z/PT10M</Domain>", "<Domain>2026-12-31T12:10:00Z</Domain>", "<Domain>2026-12-31T12:00:00Z/2026-12-31T13:00:00Z/PT30M</Domain>"] {
        #expect(throws: FeedError.self, "\(bad)") { try Catalog(times: bad) }
    }
    // As NASA sent it on January 1, 2027.
    let real = "<Domain>1998-01-01T00:00:00Z/2025-09-13T19:30:00Z/PT30M,2025-09-13T20:30:00Z/2026-01-22T00:00:00Z/PT30M,2026-01-22T01:00:00Z/2026-02-10T00:00:00Z/PT30M,2026-02-10T01:00:00Z/2027-01-01T09:30:00Z/PT30M</Domain>"
    #expect(try Catalog(times: real).newest.label == "1 Jan 2027  06:00–09:00 UTC" && Catalog(times: real).first.label == "1 Jan 1998  00:00–03:00 UTC")
}

/// Stands in for NASA's map server, up to a field and with any half-hours missing.
@MainActor private final class Server {
    var newest = step
    var missing: Set<Int> = []
    var asked: [String] = []
    /// Half-hours counted from 1970 whose picture is empty, though the list has them.
    var empty: Set<Int> = []
    var feed: NASAFeed {
        var feed = NASAFeed()
        feed.pictureSize = FakeGIBS.size
        feed.get = { address, _ in try await self.answer(address) }
        return feed
    }
    private func answer(_ address: String) throws -> Data {
        #expect(!address.contains("opendap") && !address.contains("GetCapabilities"))
        let last = PictureFeed.halfHours(of: newest).upperBound - 1, whole = last - 250 * 6...last
        if address == PictureFeed.times { return FakeGIBS.times(missing.union([last + 1]).sorted().reduce(into: (whole.lowerBound, [ClosedRange<Int>]())) { if $1 > $0.0 { $0.1.append($0.0...$1 - 1) }; $0.0 = $1 + 1 }.1) }
        asked.append(String(address.suffix(20)))
        let half = Int(try Date(asked.last!, strategy: .iso8601).timeIntervalSince1970) / 1800
        #expect(whole.contains(half) && !missing.contains(half), "asked for a time that is not on the list")
        return empty.contains(half) ? Self.clear : Self.light
    }
    private static let clear = FakeGIBS.flat(FakeGIBS.clear), light = FakeGIBS.flat(FakeGIBS.light)
}

@MainActor private func withStore(whole: Range<Int> = 0..<FieldWindow.count, _ body: @MainActor (FieldStore) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(species: .observedRain, folder: folder)
    for i in whole { try store.save(Data(count: FieldStore.fileSize), for: FieldWindow(newest: step).oldest.advanced(by: i)) }
    try await body(store)
}

/// Three fields to get. One lacks a half-hour on NASA's list and one has an empty picture, so only the third is kept.
@MainActor @Test func aFieldWithoutAllSixHalfHoursIsMissing() async throws {
    try await withStore(whole: 0..<237) { store in
        let server = Server(), fields = (-2...0).map(step.advanced(by:))
        server.missing = [PictureFeed.halfHours(of: fields[0]).lowerBound + 3]
        server.empty = [PictureFeed.halfHours(of: fields[1]).lowerBound + 5]
        let engine = Engine(stores: [store], show: .observedRain), updater = Updater(engine: engine, feed: server.feed)
        for _ in 0..<5 { _ = await updater.update() }
        #expect(fields.map(store.available.contains) == [false, false, true])
        #expect(server.asked.count == 6 + 3 * 6, "nothing of the first, the second three times and then left alone: \(server.asked.count)")
        // It comes once NASA has it.
        (server.missing, server.empty) = ([], [])
        updater.now = { .now.addingTimeInterval(86_400) }
        #expect(await updater.update() && store.available.count == 240)
        let field = try #require(store.field(fields[0]))
        #expect(Float(field.bytes.loadUnaligned(fromByteOffset: 4000, as: Float16.self)) == Float(Float16(FakeGIBS.rate(FakeGIBS.light))))
        #expect(await updater.update() && server.asked.count == 24 + 12, "nothing is asked for twice")
        #expect(updater.freshness(of: .observedRain).newest == step)
    }
}

/// A half-hour that NASA has not listed yet ends the newest field before it, and the field is not asked for.
@MainActor @Test func aFieldWaitsForItsLastHalfHour() async throws {
    try await withStore { store in
        let server = Server(), next = step.advanced(by: 1)
        server.newest = next
        server.missing = [PictureFeed.halfHours(of: next).upperBound - 1]
        let updater = Updater(engine: Engine(stores: [store], show: .observedRain), feed: server.feed)
        #expect(await updater.update() && server.asked.isEmpty && store.available.count == 240)
        server.missing = []
        #expect(await updater.update() && server.asked.count == 6 && store.available.contains(next))
    }
}

@Test func satellitePicturesAreCheckedForWhenTheyAreDue() {
    // The field of 06:00 to 09:00 follows that of 03:00 to 06:00.
    let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2027-01-01T04:30:00Z")!)!, due = Updater.due(after: newest, of: .observedRain)
    #expect(due.formatted(.iso8601) == "2027-01-01T15:00:00Z")
    #expect(Updater.wait(after: newest, of: .observedRain, now: due.addingTimeInterval(-3600)) == 3600 && Updater.wait(after: newest, of: .observedRain, now: due.addingTimeInterval(60)) == 900)
    #expect(Updater.due(after: newest) == Updater.due(after: newest, of: .rain))
    #expect(NASAFeed.atOnce(.observedRain) * PictureFeed.perField <= 6 && NASAFeed.atOnce(.rain) == NASAFeed.atOnce)
}

/// The same amount of rain has the same place on the scale and the same color in the model's layer and in this one.
@Test func satelliteRainHasTheColorsOfTheModelsRain() {
    let rain = Species.rain, seen = Species.observedRain
    #expect(seen.bottom == rain.bottom && seen.top == rain.top && seen.ticks == rain.ticks)
    for theme in [Theme.night, .day] {
        for palette in Palette.allCases {
            let style = Style(theme: theme, palette: palette).core(layers: 1)
            func color(_ species: Species, _ value: Float) -> [Float] {
                var c = [Float](repeating: 0, count: 4)
                salt_color(style, species.core, value, &c)
                return c
            }
            for value in stride(from: Float(-1.7), to: 1.6, by: 0.01).map({ pow(10, $0) }) { #expect(color(rain, value) == color(seen, value) && salt_scale_position(rain.core, value) == salt_scale_position(seen.core, value), "\(theme) \(palette) \(value)") }
            #expect(color(seen, 0.03)[3] == 0 && color(seen, 0.05)[3] > 0.05)
        }
    }
}

/// Beyond 60° the estimate is not complete, so the numbers leave that out.
@Test func theNumbersStopWhereTheEstimateIsNotComplete() throws {
    var cells = [Float16](repeating: 0, count: Int(SALT_CELLS))
    func set(_ latitude: Double, _ value: Float16) { let row = GridCell(latitude: latitude, longitude: 0).row; for i in 0..<1152 { cells[row * 1152 + i] = value } }
    set(60.25, 50); set(-60.25, 50); set(60, 2); set(-60, 2)
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try cells.withUnsafeBytes { Data($0) }.write(to: file)
    let seen = try #require(StatsCache.compute(file, of: .observedRain)), all = try #require(StatsCache.compute(file, of: .rain))
    #expect(seen.max == 2 && abs(seen.maxLatitude) == 60 && all.max == 50)
    let weights = (-240...240).map { cos(Double($0) / 4 * .pi / 180) }.reduce(0, +)
    #expect(abs(Double(seen.shareAbove) - 1 / weights) < 1e-6 && abs(Double(seen.mean) - 2 / weights) < 1e-6)
}

@Test func satelliteRainIsNotCalledModelOutputOrAMeasurement() {
    let s = Species.observedRain
    let said = ([s.name, s.title, s.scaleNote, s.legend.measure, s.legend.note, s.legend.more, s.variableNote, s.measure.value, s.cadence, s.collection, s.maker.name, s.grid, s.credit.short, s.estimate,
                 s.counted.mean, s.counted.computed, s.counted.chart, s.counted.area, s.counted.largeArea, s.counted.peak] + s.method + s.credit.lines).joined(separator: " ").lowercased()
    for word in ["geos", "assimilat", "global mean", "global area", "optical", "forecast"] { #expect(!said.contains(word), "\(word)") }
    #expect(said.replacing("not a measurement or model output", with: "").firstMatch(of: #/model|measure/#) == nil)
    for word in ["imerg", "gibs", "estimate", "clear below 0.1 mm/h", "under 0.1 is a minimum", "complete 60° n–s", "numbers computed by this app"] { #expect(said.contains(word), "\(word)") }
    #expect(!s.hasForecast && !s.isModel && s.events == [.storm] && Species.allCases.filter { !$0.isModel } == [s])
}

/// Against NASA's own server: TEST_NASA=1 ./test.sh --filter theRealPictures. Fails if NASA has changed its colors or its list of times.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_NASA"] != nil)) func theRealPictures() async throws {
    let feed = NASAFeed()
    check(table(try await feed.get("https://gibs.earthdata.nasa.gov/colormaps/v1.3/GPM_Precipitation_Rate.xml", 25)))
    let catalog = try await feed.catalog(of: .observedRain), newest = ModelStep(index: catalog.newest.index), begun = Date.now
    let field = try await feed.field(newest, of: .observedRain, in: catalog)
    #expect(FieldStore.isValid(field as NSData, of: .observedRain) && values(field).filter { $0 > 0 }.count > 50_000)
    print("NASA, \(Date.now.formatted(.iso8601)): IMERG to \(newest.label), one field in \(Date.now.timeIntervalSince(begun)) s, next due \(Updater.due(after: newest, of: .observedRain).formatted(.iso8601))")
}
