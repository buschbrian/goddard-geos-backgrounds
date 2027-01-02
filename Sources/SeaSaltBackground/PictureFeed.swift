import Foundation
import ImageIO
import SaltCore

/// Rain and snow as satellites saw them: NASA's IMERG estimate, read from the colored pictures of its Global Imagery Browse Services (GIBS).
/// One field is the mean of the six half-hours in the 3-hour period of the model's rain.
/// https://nasa-gibs.github.io/gibs-api-docs/
enum PictureFeed {
    static let layer = "IMERG_Precipitation_Rate_30min"
    /// A half-hour is named by its start.
    static let halfHour = 1_800, perField = ModelStep.seconds / halfHour
    /// IMERG's own grid of 0.1°. A picture twice as wide shows no more. In this one NASA's resizing repeats the neighbor in 2 of the 3600
    /// columns, which moved 0.1% of the colored pixels by 0.1°.
    static let size = (columns: 3600, rows: 1800)

    /// One picture: the mean of 48 for December 30 and 31, 2026, which were 710 to 775 KB.
    static let bytes = 747_000

    /// The times NASA has, in half a kilobyte. The full list of layers is 6 MB.
    static let times = "https://gibs.earthdata.nasa.gov/wmts/epsg4326/best/wmts.cgi?SERVICE=WMTS&REQUEST=DescribeDomains&VERSION=1.0.0&LAYER=\(layer)"

    static func picture(_ start: Date, columns: Int = size.columns, rows: Int = size.rows) -> String {
        "https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi?SERVICE=WMS&REQUEST=GetMap&VERSION=1.3.0&CRS=EPSG:4326&BBOX=-90,-180,90,180&STYLES=&LAYERS=\(layer)"
            + "&FORMAT=image/png&TRANSPARENT=true&WIDTH=\(columns)&HEIGHT=\(rows)&TIME=\(start.formatted(.iso8601))"
    }

    /// The half-hours of a field, counted from 1970.
    static func halfHours(of step: ModelStep) -> Range<Int> {
        let first = Int(step.date.timeIntervalSince1970 - Double(ModelStep.seconds / 2)) / halfHour
        return first..<first + perField
    }

    /// NASA's list of times, as "start/end/PT30M" or one time alone, with commas between.
    static func ranges(in reply: String) throws -> [ClosedRange<Int>] {
        func number(_ text: Substring) -> Int? {
            guard let date = try? Date(String(text), strategy: .iso8601) else { return nil }
            let seconds = Int(date.timeIntervalSince1970)
            return seconds % halfHour == 0 ? seconds / halfHour : nil
        }
        let list = reply.firstMatch(of: /<Domain>([^<]+)<\/Domain>/)?.1.split(separator: ",") ?? []
        let ranges = list.compactMap { entry -> ClosedRange<Int>? in
            let parts = entry.split(separator: "/")
            guard parts.count == 1 || parts.count == 3 && parts[2] == "PT30M", let start = number(parts[0]), let end = number(parts.count == 1 ? parts[0] : parts[1]), start <= end else { return nil }
            return start...end
        }
        guard !ranges.isEmpty, ranges.count == list.count else { throw FeedError.badReply("NASA's list of times has changed") }
        return ranges
    }

    /// Adds one picture to the sums. Its bytes are used as they come, with no color management.
    static func add(_ png: Data, to sum: inout [Float], columns: Int = size.columns, rows: Int = size.rows) throws {
        // Before anything is opened: the size that the header claims, and no more bytes than rows of the size asked for can pack to.
        let head = [UInt8](png.prefix(24))
        func number(_ at: Int) -> Int { head[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        if head.count == 24, head[12..<16].elementsEqual("IHDR".utf8), number(16) != columns || number(20) != rows { throw FeedError.badField("NASA's picture has another size") }
        // A picture cut short or damaged still opens, with the rest left blank.
        guard png.count <= rows * (columns * 4 + 1) + 65_536, png.withUnsafeBytes({ salt_png_is_whole($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }), let (image, bytes) = pixels(png) else { throw FeedError.badReply("NASA's picture did not come whole") }
        guard image.width == columns, image.height == rows else { throw FeedError.badField("NASA's picture has another size") }
        let result = bytes.withUnsafeBytes { p in
            sum.withUnsafeMutableBufferPointer { salt_picture_add(p.bindMemory(to: UInt8.self).baseAddress, columns, rows, image.bytesPerRow, $0.baseAddress) }
        }
        guard result != SALT_PICTURE_EMPTY else { throw FeedError.badField("NASA's picture is empty") }
        guard result == SALT_PICTURE_OK else { throw FeedError.badField("NASA's picture has a color that is not in its table") }
    }

    /// The image's own data, which is the PNG's pixels before anything is done for a screen. Only straight RGBA of 8 bits is read.
    static func pixels(_ png: Data) -> (image: CGImage, bytes: Data)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.alphaInfo == .last, image.byteOrderInfo == .orderDefault || image.byteOrderInfo == .order32Big,
              let data = image.dataProvider?.data as Data?, data.count >= image.bytesPerRow * image.height else { return nil }
        return (image, data)
    }

    static func field(_ pictures: [Data], columns: Int = size.columns, rows: Int = size.rows) throws -> Data {
        var sum = [Float](repeating: 0, count: Int(SALT_CELLS))
        // One at a time: each is 26 MB once it is open.
        for png in pictures { try autoreleasepool { try add(png, to: &sum, columns: columns, rows: rows) } }
        var field = Data(count: FieldStore.fileSize)
        field.withUnsafeMutableBytes { salt_picture_mean(sum, Int32(pictures.count), $0.bindMemory(to: UInt16.self).baseAddress) }
        return field
    }
}

extension Catalog {
    /// From the list of half-hours. The newest field is the newest with all six.
    init(times reply: String) throws {
        let ranges = try PictureFeed.ranges(in: reply), perField = PictureFeed.perField
        func has(_ step: ModelStep) -> Bool { PictureFeed.halfHours(of: step).allSatisfy { half in ranges.contains { $0.contains(half) } } }
        let low = ranges.map(\.lowerBound).min()!, high = ranges.map(\.upperBound).max()!
        // A list shorter than a field has no whole one, and its bounds cross.
        let from = (low + perField - 1) / perField, to = (high + 1) / perField, all = min(from, to)..<to
        guard let first = all.lazy.map({ ModelStep(index: $0) }).first(where: has), let last = all.reversed().lazy.map({ ModelStep(index: $0) }).first(where: has) else {
            throw FeedError.badReply("NASA's list of times has no whole 3 hours")
        }
        (self.first, count, halfHours) = (first, first.distance(to: last) + 1, ranges)
    }
}

extension NASAFeed {
    /// All six pictures or nothing. A time that is not on NASA's list is never asked for, because the answer would be an empty picture.
    func observed(_ step: ModelStep, in catalog: Catalog) async throws -> Data {
        let wanted = PictureFeed.halfHours(of: step), size = pictureSize, get = get
        guard let have = catalog.halfHours, wanted.allSatisfy({ half in have.contains { $0.contains(half) } }) else { throw FeedError.badField("NASA does not have all of \(step.label)") }
        let pictures = try await withThrowingTaskGroup(of: Data.self) { group in
            for half in wanted {
                let address = PictureFeed.picture(Date(timeIntervalSince1970: Double(half * PictureFeed.halfHour)), columns: size.columns, rows: size.rows)
                group.addTask { try await get(address, 90) }
            }
            return try await group.reduce(into: [Data]()) { $0.append($1) }
        }
        let field = try PictureFeed.field(pictures, columns: size.columns, rows: size.rows)
        await arrived(PictureFeed.times)
        return field
    }
}
