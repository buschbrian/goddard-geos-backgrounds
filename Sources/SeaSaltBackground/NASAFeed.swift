import Foundation
import SaltCore

enum FeedError: Error, CustomStringConvertible {
    /// The server did not send a field: a page, an error, or a reply cut short.
    case badReply(String)
    /// The server sent this field, and it is no good.
    case badField(String)
    var description: String {
        switch self { case .badReply(let what), .badField(let what): what }
    }
}

/// What NASA's subset server holds right now, from its attribute page.
struct Catalog: Equatable {
    let first: ModelStep
    let count: Int
    /// An hourly series has three fields for each step, and some before the first.
    private var perStep = 1, lead = 0
    /// Where NASA's combined series starts, when only that one has every part of the layer. It goes on into a forecast, so each field is checked.
    var combined: ModelStep?
    /// Only for what comes as pictures: every half-hour NASA has.
    var halfHours: [ClosedRange<Int>]?
    var newest: ModelStep { first.advanced(by: count - 1) }

    /// The run starts when its name says, and has every field from the next one on.
    func covers(_ run: ForecastRun, after analysis: ModelStep) -> Bool {
        first == run.first && first <= analysis.advanced(by: 1) && newest >= analysis.advanced(by: FieldWindow.forecastCount)
    }

    /// Where the server has a step in its series.
    func index(of step: ModelStep) -> Int { lead + perStep * first.distance(to: step) }

    /// From an hourly series only the fields at the times of steps count.
    init(das: String, offset: Int = ModelStep.seconds / 2, isHourly: Bool = false) throws {
        let perStep = isHourly ? 3 : 1, apart = ModelStep.seconds / perStep
        guard let block = das.firstMatch(of: /\n\s*time \{(.*?)\}/.dotMatchesNewlines())?.1,
              let size = block.firstMatch(of: /grads_size "(\d+)"/).flatMap({ Int($0.1) }), size > 0,
              let start = block.firstMatch(of: /grads_min "([\w:]+)"/).map({ String($0.1) }),
              block.contains("grads_step \"\(apart / 60)mn\""),
              let date = (start.contains(":") ? ModelStep.catalogFormat : ModelStep.catalogHourFormat).date(from: start),
              let lead = (0..<min(perStep, size)).first(where: { ModelStep(date: date + Double($0 * apart), offset: offset) != nil }),
              let first = ModelStep(date: date + Double(lead * apart), offset: offset)
        else { throw FeedError.badReply("NASA's catalog page has changed") }
        self.first = first
        (self.perStep, self.lead) = (perStep, lead)
        count = (size - lead - 1) / perStep + 1
    }
}

struct NASAFeed {
    /// Only tests ask for smaller ones.
    var pictureSize = PictureFeed.size

    static func base(_ species: Species) -> String {
        "https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/" + species.collection
    }

    /// The analysis with the latest forecast after it.
    static func combined(_ species: Species) -> String {
        "https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/seamless/\(species.collection).latest"
    }

    static func address(of run: ForecastRun, for species: Species) -> String {
        "https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/fcast/\(species.collection)/\(species.collection).\(run.name)"
    }

    /// Requests to one server at once, whatever number of layers wait for it. It was ten until January 1, 2027.
    static let atOnce = 4
    /// A field made of pictures asks for six.
    static func atOnce(_ species: Species) -> Int { species.isModel ? atOnce : 1 }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90
        // Carbon fields side by side on a slow line. A connection that sends nothing ends after 90 seconds anyway.
        c.timeoutIntervalForResource = 900
        c.httpMaximumConnectionsPerHost = atOnce
        // The first run is 450 MB or more for each layer, so stay off phone hotspots and Low Data Mode networks.
        c.allowsExpensiveNetworkAccess = false
        c.allowsConstrainedNetworkAccess = false
        return URLSession(configuration: c)
    }()

    /// One for every layer and every pass.
    private static let pace = HostPace()

    /// An address and a time limit in seconds. Tests put a server of their own here.
    var get: @Sendable (String, TimeInterval) async throws -> Data = { try await paced($0, pace) { [timeout = $1] in try await fetch($0, timeout) } }
    /// Told the address of each field that came whole, which is what makes a server's next rest short again.
    var arrived: @Sendable (String) async -> Void = { await pace.arrived($0) }

    static func paced(_ address: String, _ pace: HostPace, _ fetch: @Sendable (String) async throws -> ServerReply) async throws -> Data {
        let reply = try await pace.send(address, fetch)
        guard reply.isAnswer else { throw FeedError.badReply("NASA's server returned an error") }
        return reply.data
    }

    /// The most bytes an address can rightly send.
    static func largest(_ address: String) -> Int {
        // A picture is smaller than its pixels.
        guard address.contains("/dods/") else { return PictureFeed.size.columns * PictureFeed.size.rows * 4 }
        // Each part of a field is its length twice, its values, and its time, latitudes and longitudes in the same form.
        let page = 1_000_000, part = 8 + SALT_CELLS.rawInt * 4 + 16 + 16 + (SALT_ROWS.rawInt + SALT_COLUMNS.rawInt) * 8
        return page + (address.firstIndex(of: "?").map { address[$0...].split(separator: ",").count } ?? 0) * part
    }

    static func fetch(_ address: String, _ timeout: TimeInterval, session: URLSession = session) async throws -> ServerReply {
        let (bytes, response) = try await session.bytes(for: URLRequest(url: URL(string: address)!, timeoutInterval: timeout))
        defer { bytes.task.cancel() }
        let http = response as? HTTPURLResponse, most = largest(address)
        var reply = ServerReply(status: http?.statusCode ?? 0, retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
        guard reply.isAnswer else { return reply }
        var data: [UInt8] = []
        // The server gives no length, so stop as it arrives.
        for try await byte in bytes {
            data.append(byte)
            if data.count > most { throw FeedError.badReply("NASA's reply is too long") }
        }
        reply.data = Data(data)
        return reply
    }

    func catalog(of species: Species) async throws -> Catalog {
        guard species.isModel else { return try Catalog(times: String(decoding: await get(PictureFeed.times, 25), as: UTF8.self)) }
        func has(_ page: String) -> Bool { species.variable.split(separator: ",").allSatisfy { page.contains(" \($0) {") } }
        let page = String(decoding: try await get(Self.base(species) + ".das", 25), as: UTF8.self)
        var catalog = try Catalog(das: page, offset: species.timeOffset, isHourly: species.hours == 1)
        guard !has(page) else { return catalog }
        // The combined series is known only for fields three hours apart.
        guard species.hours != 1 else { throw FeedError.badReply("NASA's server does not have \(species.name)") }
        // On December 31, 2026 brown carbon came to the analysis series and went again the same day.
        let other = String(decoding: try await get(Self.combined(species) + ".das", 25), as: UTF8.self)
        guard has(other) else { throw FeedError.badReply("NASA's server does not have every part of \(species.name)") }
        catalog.combined = try Catalog(das: other, offset: species.timeOffset).first
        return catalog
    }

    /// The newest run that covers the 5 days after an analysis field. Nil if NASA has none yet.
    func run(of species: Species, after newest: ModelStep) async throws -> (ForecastRun, Catalog)? {
        for daysAgo in 0...3 {
            // The latest run that can still meet the analysis starts up to two fields after it. The Mac's clock has no part in this.
            let run = ForecastRun(dayOf: newest.advanced(by: 2 - 8 * daysAgo))
            // A run that is not there answers with an error page, which is not a catalog.
            let page = String(decoding: try await get(Self.address(of: run, for: species) + ".das", 25), as: UTF8.self)
            if let catalog = try? Catalog(das: page), catalog.covers(run, after: newest) { return (run, catalog) }
        }
        return nil
    }

    func field(_ step: ModelStep, of species: Species, in catalog: Catalog, at address: String? = nil) async throws -> Data {
        guard species.isModel else { return try await observed(step, in: catalog) }
        let query = try Self.query(step, of: species, in: catalog, at: address)
        guard address == nil, catalog.combined != nil else {
            let field = try Self.decode(await get(query, 90), of: species, expecting: step)
            await arrived(query)
            return field
        }
        // A new time may still be a forecast in the combined series. One row of the analysis tells, to the last bit.
        let variable = String(species.variable.prefix { $0 != "," }), t = catalog.first.distance(to: step)
        async let strip = get(Self.base(species) + ".dods?\(variable)[\(t):\(t)][\(Self.row):\(Self.row)][0:\(SALT_COLUMNS.rawInt - 1)]", 90)
        let reply = try await get(query, 90), field = try Self.decode(reply, of: species, expecting: step)
        await arrived(query)
        guard let mine = Self.values(of: variable, in: reply, row: Self.row), let theirs = Self.row(of: variable, at: step, in: try await strip), mine == theirs else {
            throw FeedError.badReply("\(step.label) is not the analysis yet in NASA's combined series")
        }
        return field
    }
    /// The equator.
    private static let row = 360
    /// The same row asked for alone. It must be one row, at its own time.
    private static func row(of variable: String, at step: ModelStep, in reply: Data) -> Data? {
        let size = SALT_COLUMNS.rawInt * 4
        guard let start = reply.range(of: Data("\nData:\n".utf8))?.upperBound, reply.endIndex >= start + 8 + size + 16 + 16 + 8 + SALT_COLUMNS.rawInt * 8,
              String(decoding: reply[..<start], as: UTF8.self).contains(" \(variable)[time = 1][lat = 1][lon = \(SALT_COLUMNS.rawInt)]") else { return nil }
        func whole(_ at: Int, _ bytes: Int) -> UInt64 { reply[at..<at + bytes].reduce(0) { $0 << 8 | UInt64($1) } }
        /// Its length twice, then its values.
        func list(_ at: Int, _ count: Int) -> [Double]? {
            guard whole(at, 4) == count, whole(at + 4, 4) == count else { return nil }
            return (0..<count).map { Double(bitPattern: whole(at + 8 + $0 * 8, 8)) }
        }
        let time = start + 8 + size, columns = SALT_COLUMNS.rawInt
        guard whole(start, 4) == columns, whole(start + 4, 4) == columns, let days = list(time, 1)?[0], list(time + 16, 1) == [0],
              let across = list(time + 32, columns), across.indices.allSatisfy({ abs(across[$0] - (-180 + 0.3125 * Double($0))) < 1e-6 }) else { return nil }
        return isTime(days, of: step) ? reply[(start + 8)..<(start + 8 + size)] : nil
    }
    /// One row of a whole field in a reply. NASA sends the parts of a sum in an order of its own.
    private static func values(of variable: String, in reply: Data, row: Int) -> Data? {
        guard let start = reply.range(of: Data("\nData:\n".utf8))?.upperBound,
              let place = String(decoding: reply[..<start], as: UTF8.self).matches(of: /Float32 (\w+)\[time/).firstIndex(where: { $0.1 == variable }) else { return nil }
        // Each part is its length twice, its values, and its time, latitudes and longitudes in the same form.
        let part = 8 + SALT_CELLS.rawInt * 4 + 16 + 16 + (SALT_ROWS.rawInt + SALT_COLUMNS.rawInt) * 8
        let size = SALT_COLUMNS.rawInt * 4, at = start + place * part + 8 + row * size
        return at + size <= reply.endIndex ? reply[at..<at + size] : nil
    }

    /// address is a forecast run's. Without one, the analysis.
    static func query(_ step: ModelStep, of species: Species, in catalog: Catalog, at address: String? = nil) throws -> String {
        let combined = address == nil ? catalog.combined : nil, t = combined?.distance(to: step) ?? catalog.index(of: step)
        guard t >= 0, (catalog.first...catalog.newest).contains(step) else { throw FeedError.badReply("\(step.label(hours: species.hours)) is not on the server") }
        let part = "[\(t):\(t)][0:\(SALT_ROWS.rawInt - 1)][0:\(SALT_COLUMNS.rawInt - 1)]"
        let query = "?" + species.variable.split(separator: ",").map { $0 + part }.joined(separator: ",")
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(.init(charactersIn: "[]")))!
        return (address ?? (combined == nil ? base(species) : self.combined(species))) + ".dods" + query
    }

    /// Every time of a field is a whole number of sixteenths of a day, which the server's days hold exactly. This leaves a tenth of a second for its own arithmetic.
    private static func isTime(_ days: Double, of step: ModelStep) -> Bool { abs(days - step.serverDays) < 1e-6 }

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
        guard result != SALT_DECODE_MALFORMED else { throw FeedError.badReply("\(step.label(hours: species.hours)) did not come whole") }
        guard result == SALT_DECODE_OK else { throw FeedError.badField("\(step.label(hours: species.hours)) failed its data check") }
        guard isTime(days, of: step) else { throw FeedError.badField("\(step.label(hours: species.hours)) came back with another date") }
        return field
    }
}

struct ServerReply: Sendable {
    var data = Data()
    let status: Int
    var retryAfter: String?
    /// NASA answers for a run that is not there with an error page, as 200 or 404. Neither passes for a catalog or a field.
    var isAnswer: Bool { status == 200 || status == 404 }
    /// The server's own word that it wants fewer requests.
    var isBusy: Bool { status == 429 || status == 503 }
}

/// Shares each server out among all layers, and leaves it alone for a while when it fails or asks for that. It never asks twice by itself.
actor HostPace {
    /// Failures with no answer between them before the server is left alone.
    static let patience = 3
    /// Seconds: the first rest, which doubles each time, the longest of those, and the longest that a server may ask for.
    static let rest = 60.0, longestRest = 900.0, longestAsked = 3600.0
    /// What a request gets while its server is left alone. It says nothing about the field.
    static let resting = URLError(.cannotConnectToHost)

    private struct Host {
        var busy = 0, failures = 0, rests = 0, until = -Double.infinity
        var waiting: [(id: UUID, go: CheckedContinuation<Bool, Never>)] = []
    }
    private var hosts: [String: Host] = [:]
    private let now: @Sendable () -> Double

    /// Seconds on a clock that nobody sets. Tests give their own.
    init(now: @escaping @Sendable () -> Double = { [start = ContinuousClock.now] in start.duration(to: .now) / .seconds(1) }) { self.now = now }

    func send(_ address: String, _ fetch: @Sendable (String) async throws -> ServerReply) async throws -> ServerReply {
        let host = URL(string: address)?.host() ?? ""
        try check(host)
        try await enter(host)
        defer { leave(host) }
        // It may have failed for others meanwhile.
        try check(host)
        do {
            let reply = try await fetch(address)
            // An answer ends the count of failures. It does not make the next rest short again: lists can answer while every field fails.
            if reply.isAnswer { hosts[host]!.failures = 0 } else { failed(host, asks: Self.wait(reply), isBusy: reply.isBusy) }
            return reply
        } catch {
            // Not a Mac without a network. A reset at the secure greeting counts: a server that refuses an address answers so.
            if let code = (error as? URLError)?.code, [.timedOut, .cannotConnectToHost, .networkConnectionLost, .badServerResponse, .secureConnectionFailed].contains(code) { failed(host) }
            throw error
        }
    }

    /// A field came whole, so the server is well and its next rest starts short again.
    func arrived(_ address: String) { hosts[URL(string: address)?.host() ?? ""]?.rests = 0 }

    private func check(_ host: String) throws { if let until = hosts[host]?.until, until > now() { throw Self.resting } }

    private func failed(_ host: String, asks: Double? = nil, isBusy: Bool = false) {
        let now = now()
        hosts[host]!.failures += 1
        // Those already under way when the rest began do not make it longer. A busy server is left alone at once.
        if isBusy || hosts[host]!.failures >= Self.patience, hosts[host]!.until <= now {
            hosts[host]!.until = now + min(Self.rest * Double(1 << min(hosts[host]!.rests, 10)), Self.longestRest)
            hosts[host]!.rests += 1
        }
        // What the server asks for counts only if it is longer.
        if let asks { hosts[host]!.until = max(hosts[host]!.until, now + min(asks, Self.longestAsked)) }
    }

    /// A number of seconds or a date, with a reply that says the server is busy.
    private static func wait(_ reply: ServerReply) -> Double? {
        guard reply.isBusy, let words = reply.retryAfter,
              let seconds = Double(words) ?? headerFormat.date(from: words)?.timeIntervalSinceNow, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }
    private static let headerFormat = ModelStep.format("EEE, d MMM yyyy HH:mm:ss 'GMT'")

    private func enter(_ host: String) async throws {
        if hosts[host, default: Host()].busy < NASAFeed.atOnce { return hosts[host, default: Host()].busy += 1 }
        let id = UUID()
        let isIn = await withTaskCancellationHandler {
            await withCheckedContinuation { go in
                if Task.isCancelled { go.resume(returning: false) } else { hosts[host]!.waiting.append((id, go)) }
            }
        } onCancel: { Task { await self.giveUp(id, at: host) } }
        guard isIn else { throw CancellationError() }
    }
    /// The next in line takes the place.
    private func leave(_ host: String) {
        if hosts[host]!.waiting.isEmpty { hosts[host]!.busy -= 1 } else { hosts[host]!.waiting.removeFirst().go.resume(returning: true) }
    }
    private func giveUp(_ id: UUID, at host: String) {
        guard let i = hosts[host]!.waiting.firstIndex(where: { $0.id == id }) else { return }
        hosts[host]!.waiting.remove(at: i).go.resume(returning: false)
    }
}

/// A named type on purpose. Swift 6.4.4's optimizer zeroes the step if a task group returns this pair as a tuple.
struct Download: Sendable {
    let step: ModelStep
    let species: Species
    let result: Result<Data, Error>

    init(_ step: ModelStep, of species: Species = .salt, using fetch: (ModelStep) async throws -> Data) async {
        (self.step, self.species) = (step, species)
        do { result = .success(try await fetch(step)) } catch { result = .failure(error) }
    }
}

extension BinaryInteger { var rawInt: Int { Int(self) } }
