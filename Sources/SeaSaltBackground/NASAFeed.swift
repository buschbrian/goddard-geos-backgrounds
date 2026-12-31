import Foundation
import SaltCore

enum FeedError: Error, CustomStringConvertible {
    case badReply(String)
    var description: String {
        switch self { case .badReply(let what): what }
    }
}

/// What NASA's subset server holds right now, from its attribute page.
struct Catalog: Equatable {
    let first: ModelStep
    let count: Int
    var newest: ModelStep { first.advanced(by: count - 1) }

    init(das: String, offset: Int = ModelStep.seconds / 2) throws {
        guard let block = das.firstMatch(of: /\n\s*time \{(.*?)\}/.dotMatchesNewlines())?.1,
              let size = block.firstMatch(of: /grads_size "(\d+)"/).flatMap({ Int($0.1) }), size > 0,
              let start = block.firstMatch(of: /grads_min "([\w:]+)"/).map({ String($0.1) }),
              block.contains("grads_step \"180mn\""),
              let date = (start.contains(":") ? ModelStep.catalogFormat : ModelStep.catalogHourFormat).date(from: start),
              let first = ModelStep(date: date, offset: offset)
        else { throw FeedError.badReply("NASA's catalog page has changed") }
        self.first = first
        count = size
    }
}

struct NASAFeed {
    static func base(_ species: Species) -> String {
        "https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/" + species.collection
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90
        c.timeoutIntervalForResource = 240
        c.httpMaximumConnectionsPerHost = 3
        // The first run is about 450 MB for each layer, so stay off phone hotspots and Low Data Mode networks.
        c.allowsExpensiveNetworkAccess = false
        c.allowsConstrainedNetworkAccess = false
        return URLSession(configuration: c)
    }()

    private static func get(_ address: String, timeout: TimeInterval = 90) async throws -> Data {
        let (data, response) = try await session.data(for: URLRequest(url: URL(string: address)!, timeoutInterval: timeout))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw FeedError.badReply("NASA's server returned an error")
        }
        return data
    }

    static func catalog(of species: Species) async throws -> Catalog {
        try Catalog(das: String(decoding: await get(base(species) + ".das", timeout: 25), as: UTF8.self), offset: species.timeOffset)
    }

    static func field(_ step: ModelStep, of species: Species, in catalog: Catalog) async throws -> Data {
        let t = catalog.first.distance(to: step)
        guard (0..<catalog.count).contains(t) else { throw FeedError.badReply("\(step.label) is not on the server") }
        let query = "?\(species.variable)[\(t):\(t)][0:\(SALT_ROWS.rawInt - 1)][0:\(SALT_COLUMNS.rawInt - 1)]"
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(.init(charactersIn: "[]")))!
        return try decode(await get(base(species) + ".dods" + query), of: species, expecting: step)
    }

    /// Rejects a field unless its grid, values and own timestamp are all as expected.
    static func decode(_ reply: Data, of species: Species, expecting step: ModelStep) throws -> Data {
        var field = Data(count: FieldStore.fileSize)
        var days = 0.0
        let result = field.withUnsafeMutableBytes { out in
            reply.withUnsafeBytes { bytes in
                salt_decode(species.core, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                            out.bindMemory(to: UInt16.self).baseAddress, &days)
            }
        }
        guard result == SALT_DECODE_OK else { throw FeedError.badReply("\(step.label) failed its data check") }
        guard abs(days - step.serverDays) < 0.001 else { throw FeedError.badReply("\(step.label) came back with another date") }
        return field
    }
}

/// A named type on purpose. Swift 6.4.4's optimizer zeroes the step if a task group returns this pair as a tuple.
struct Download: Sendable {
    let step: ModelStep
    let result: Result<Data, Error>

    init(_ step: ModelStep, using fetch: (ModelStep) async throws -> Data) async {
        self.step = step
        do { result = .success(try await fetch(step)) } catch { result = .failure(error) }
    }
}

extension BinaryInteger { var rawInt: Int { Int(self) } }
