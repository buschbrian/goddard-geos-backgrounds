import AppKit
import Testing
@testable import SeaSaltBackground

/// The Satellite Situation Center's reply of January 1, 2027, cut to its first 20 minutes.
private let file = URL(filePath: "Tests/Fixtures/satellites-20270101.json")
private let start = ISO8601DateFormatter().date(from: "2027-01-01T15:00:00Z")!
private func length(_ p: SIMD3<Double>) -> Double { (p * p).sum().squareRoot() }

/// A reply in the center's form, with satellites that stand still or move east along the equator.
private func reply(_ ids: [String] = Satellite.all.map(\.id), from first: Date, minutes: Int, longitude: Double = 0, perMinute: Double = 0) -> Data {
    func list(_ values: [Any]) -> [Any] { ["java.util.ArrayList", values] }
    let text = Date.ISO8601FormatStyle(includingFractionalSeconds: true), turns = (0...minutes).map { (longitude + Double($0) * perMinute) * .pi / 180 }
    let satellites = ids.map { id -> [Any] in
        let at: [String: Any] = ["CoordinateSystem": "GEO", "X": list(turns.map { 7_200 * cos($0) }), "Y": list(turns.map { 7_200 * sin($0) }), "Z": list(turns.map { _ in 0 })]
        let times = (0...minutes).map { ["javax.xml.datatype.XMLGregorianCalendar", (first + Double($0) * 60).formatted(text)] }
        return ["SatelliteData", ["Id": id, "Coordinates": list([["CoordinateData", at]]), "Time": list(times)] as [String: Any]]
    }
    return try! JSONSerialization.data(withJSONObject: ["Response", ["Result": ["DataResult", ["Data": list(satellites)]]]] as [Any])
}

@Test func aRealReplyOfSatellitesIsRead() throws {
    let data = try Data(contentsOf: file), tracks = try SatelliteFeed.decode(data)
    #expect(tracks.map(\.id) == Satellite.all.map(\.id))
    // The center's own latitudes and longitudes, as they stand in the reply.
    let text = String(decoding: data, as: UTF8.self)
    func lists(_ name: String) -> [[Double]] { text.matches(of: try! Regex("\"\(name)\":\\[\"java.util.ArrayList\",\\[([^\\]]*)\\]", as: (Substring, Substring).self)).map { $0.1.split(separator: ",").map { Double($0)! } } }
    let latitudes = lists("Latitude"), longitudes = lists("Longitude")
    #expect(latitudes.count == tracks.count && longitudes.count == tracks.count)
    for (n, track) in tracks.enumerated() {
        #expect(track.times == (0...20).map { start.timeIntervalSince1970 + Double($0) * 60 })
        for (i, p) in track.places.enumerated() {
            #expect(length(p / length(p) - NaturalEvent.point(latitude: latitudes[n][i], longitude: longitudes[n][i])) < 1e-5, "\(track.id)")
            #expect((500...900).contains((length(p) - 1) * 6_371), "\(track.id)")
        }
    }
}

@Test func aSatelliteIsShownOnlyBetweenItsPoints() throws {
    // A circle 829 km up, 3.6° a minute.
    let track = try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 10, perMinute: 3.6))[0], zero = start.timeIntervalSince1970
    for seconds in stride(from: 0.0, through: 600, by: 7.5) {
        let p = try #require(track.place(at: zero + seconds)), real = NaturalEvent.point(latitude: 0, longitude: seconds * 0.06) * (7_200 / 6_371)
        #expect(length(p - real) * 6_371 < 0.1, "off by \(length(p - real) * 6_371) km")
    }
    #expect(track.place(at: zero) == track.places[0] && track.place(at: zero + 600) == track.places[10])
    #expect(track.place(at: zero - 0.01) == nil && track.place(at: zero + 600.01) == nil)
    // Two minutes without a point are a gap, but the points at its ends are known.
    let gap = SatelliteTrack(id: "x", times: [0, 60, 180, 240], places: Array(track.places[0...3]))
    #expect(gap.place(at: 59) != nil && gap.place(at: 120) == nil && gap.place(at: 180) == track.places[2] && gap.place(at: 200) != nil)
}

@Test func badSatelliteRepliesAreRefused() throws {
    for bad in ["", "<html>busy</html>", "{}", "[]", "[\"Response\", {\"Result\": 5}]", "[\"Response\", {\"Result\": [\"DataResult\", {\"Data\": [\"java.util.ArrayList\", []]}]}]"] {
        #expect(throws: FeedError.self) { try SatelliteFeed.decode(Data(bad.utf8)) }
    }
    #expect(throws: FeedError.self, "not one of ours") { try SatelliteFeed.decode(reply(["iss"], from: start, minutes: 5)) }
    #expect(throws: FeedError.self) { try SatelliteFeed.decode(Data(count: SatelliteFeed.largest + 1)) }
    // A point inside the Earth or far away is a mistake. The rest stays.
    let text = String(decoding: reply(["aqua", "noaa20", "noaa20"], from: start, minutes: 5), as: UTF8.self)
    let tracks = try SatelliteFeed.decode(Data(text.replacingOccurrences(of: "[7200,", with: "[72,").utf8))
    #expect(tracks.map(\.id) == ["noaa20"] && tracks[0].times.count == 5)
}

/// The rule against the plain geometry: the line from the camera to the satellite must not pass through the globe.
@Test func whatIsBehindTheEarthIsHidden() {
    var random = SystemRandomNumberGenerator(), hidden = 0
    for zoom in [1, 3.5] {
        let sight = Sight(center: CGPoint(x: 300, y: 200), radius: 100, longitude: 0, latitude: 0, zoom: zoom), camera = SIMD3(0, 0, Sight.distance)
        for _ in 0..<20_000 {
            var p = SIMD3<Double>.random(in: -1...1, using: &random)
            guard length(p) > 0.1 else { continue }
            p *= Double.random(in: 1.05...1.2, using: &random) / length(p)
            let along = p - camera, t = min(max(-(camera * along).sum() / (along * along).sum(), 0), 1), isBlocked = length(camera + along * t) < 1
            #expect((sight.seeAbove(p) == nil) == isBlocked)
            if isBlocked { hidden += 1 }
        }
    }
    #expect(hidden > 5_000)
}

private let size = CGSize(width: 1800, height: 1169)
private let layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104))
@MainActor private func layer(_ tracks: [SatelliteTrack], _ layout: Layout = layout) -> SatellitesLayer {
    let layer = SatellitesLayer(pixelsPerPoint: 1, look: Style(tilt: .equator))
    layer.setTracks(tracks)
    layer.place(layout)
    return layer
}
private func view(_ longitude: Double, of city: Place? = nil) -> Engine.Moment {
    Engine.Moment(phase: 0.5, longitude: longitude, view: city.map { Flight.View(place: $0) }, saltOpacity: 1)
}
@MainActor private func words(_ layer: CALayer) -> [String] {
    (layer.sublayers ?? []).compactMap { $0 as? CATextLayer }.filter { !$0.isHidden }.compactMap { $0.string as? String }
}

@MainActor @Test func aSatelliteIsDrawnOnlyOnThisSide() throws {
    let marks = layer(try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 20)))
    let radius = layout.radius / layout.zoom, middle = layout.center.x / layout.zoom
    func look(_ longitude: Double) -> SatellitesLayer.Shown? { marks.update(view(longitude), now: start + 600, at: nil); return marks.shown.first }
    #expect(abs(look(0)!.anchor.x - middle) < 1e-6 && look(0)!.opacity == 1)
    #expect(look(180) == nil && look(140) == nil && look(-140) == nil)
    // Above the edge it is seen past it, which nothing on the ground is.
    let past = try #require(look(-90))
    #expect(past.anchor.x > middle + radius * 1.1 && past.anchor.x < middle + radius * 1.14)
    // The rest of the trail goes with it.
    marks.update(view(180), now: start + 600, at: nil)
    #expect(marks.sublayers![0].sublayers!.allSatisfy { $0.isHidden })
    // Closer, the disc is a window.
    marks.update(view(0, of: Place("Here", 0, 0)), now: start + 600, at: nil)
    #expect(marks.shown.count == 1)
    marks.update(view(40, of: Place("There", 0, 40)), now: start + 600, at: nil)
    #expect(marks.shown.isEmpty)
}

/// 7.1 to 7.5 km a second over the ground's own frame, so 2,130 to 2,260 km in five minutes.
@MainActor @Test func satellitesMoveAsFastAsTheyDo() throws {
    let tracks = try SatelliteFeed.decode(Data(contentsOf: file)), now = start.timeIntervalSince1970 + 600
    for track in tracks {
        let way = (0..<300).map { length(track.place(at: now + Double($0) + 1)! - track.place(at: now + Double($0))!) * 6_371 }.reduce(0, +)
        #expect((2_100...2_280).contains(way), "\(track.id): \(way) km")
    }
}

@MainActor @Test func theCaptionSaysNowOnlyWithAPositionForNow() throws {
    let marks = layer(try SatelliteFeed.decode(Data(contentsOf: file)))
    marks.update(view(0), now: start + 620, at: nil)
    #expect(words(marks) == ["Satellites now, 15:10 UTC", "Positions: NASA Satellite Situation Center"])
    for now in [start - 1, start + 1_201, start + 86_400] {
        marks.update(view(0), now: now, at: nil)
        #expect(words(marks).isEmpty && marks.shown.isEmpty)
    }
    let none = layer([])
    none.update(view(0), now: start, at: nil)
    #expect(words(none).isEmpty)
}

/// Half an hour of turning at the Normal speed with cities, drawn as the desktop draws it.
@MainActor @Test func satelliteNamesGiveWayAndDoNotFlicker() throws {
    let tracks = try SatelliteFeed.decode(Data(contentsOf: file)), marks = layer(tracks), places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: .equator))
    places.place(layout)
    var since: [String: Double] = [:], before: [String: SatellitesLayer.Shown] = [:], came = 0, short = 0
    for frame in 0..<28_800 {
        let time = Double(frame) / 60, moment = view(-1.5 * time)
        places.update(longitude: moment.longitude, at: time)
        marks.update(moment, now: start + 300 + time, at: time, names: places.shown)
        let named = marks.shown.filter { $0.box != nil }
        for (i, a) in named.enumerated() {
            for b in named[..<i] { #expect(!a.box!.intersects(b.box!)) }
            // One that is leaving may still be fading while a city draws near.
            for city in places.shown where city.opacity > 0.5 { #expect(!a.box!.insetBy(dx: 2, dy: 2).intersects(city.box), "\(a.id) over \(city.name)") }
            if before[a.id]?.box == nil { (came, since[a.id]) = (came + 1, time) }
        }
        for (id, old) in before where old.box != nil && !named.contains(where: { $0.id == id }) { if time - since[id]! < 1 { short += 1 } }
        before = Dictionary(uniqueKeysWithValues: marks.shown.map { ($0.id, $0) })
    }
    #expect(came > 20 && Double(short) < Double(came) * 0.1, "\(short) of \(came) stayed for less than a second")
}

private actor Center {
    var replies: [Result<Data, Error>], asked: [Date] = []
    init(_ replies: [Result<Data, Error>]) { self.replies = replies }
    func next(_ now: Date) throws -> Data {
        asked.append(now)
        return try replies.removeFirst().get()
    }
}

@MainActor @Test func satellitesAreAskedForOnceADay() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    func full(_ now: Date) -> Data { reply(["noaa20"], from: now - SatelliteFeed.before, minutes: 36 * 60 + 10) }
    let day = 86_400.0, first = full(start), offline = Result<Data, Error>.failure(URLError(.notConnectedToInternet))
    let center = Center([offline, .success(first), offline, .failure(SatelliteFeed.Busy(seconds: 7_200)), .success(Data("<html>".utf8)), .success(reply(["noaa20"], from: start, minutes: 5)), .success(full(start + day + 20_000))])
    let store = SatelliteStore(file: file) { try await center.next($0) }
    store.run(false)
    await store.load()
    #expect(await center.asked.isEmpty && store.tracks.isEmpty)
    // Nothing here yet, so it tries again soon.
    #expect(await store.refresh(now: start) == SatelliteStore.retryEmpty)
    #expect(await store.refresh(now: start + 900) == day - 900)
    #expect(try Data(contentsOf: file) == first)
    #expect(await store.refresh(now: start + 6 * 3_600) == 18 * 3_600)
    #expect(await center.asked.count == 2)
    // Half a day is left to get through failures with.
    #expect(await store.refresh(now: start + day) == SatelliteStore.retry)
    #expect(await store.refresh(now: start + day + 3_600) == 7_200, "as long as the center asks")
    #expect(await store.refresh(now: start + day + 5_000) == 5_800)
    #expect(await center.asked.count == 4, "nothing is asked before then")
    for later in [10_800.0, 14_400] { #expect(await store.refresh(now: start + day + later) == SatelliteStore.retry, "no positions for now in it") }
    #expect(try Data(contentsOf: file) == first && store.tracks[0].place(at: (start + day + 14_400).timeIntervalSince1970) != nil)
    #expect(await store.refresh(now: start + day + 20_000) == day)
    #expect(await center.asked.count == 7)
    // The next start reads what was kept.
    let again = SatelliteStore(file: file) { _ in throw URLError(.notConnectedToInternet) }
    await again.load()
    #expect(again.tracks == store.tracks)
    // A list that ends early is not asked for more than once an hour.
    let brief = SatelliteStore(file: file) { reply(["noaa20"], from: $0 - SatelliteFeed.before, minutes: 90) }
    #expect(await brief.refresh(now: start) == 3_600)
}

/// Answers in place of the Satellite Situation Center.
private final class StandIn: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        // The test says what to answer with in a header of the session.
        let wish = request.value(forHTTPHeaderField: "X-Answer")!.split(separator: "|").map(String.init)
        let headers = wish.count > 1 ? ["Retry-After": wish[1]] : [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Int(wish[0])!, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("\(request.url!.absoluteString) \(request.value(forHTTPHeaderField: "Accept") ?? "")".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func theCenterCanAskForFewerRequests() async throws {
    func ask(_ answer: String) async throws -> String {
        let setup = URLSessionConfiguration.ephemeral
        (setup.protocolClasses, setup.httpAdditionalHeaders) = ([StandIn.self], ["X-Answer": answer])
        return String(decoding: try await SatelliteFeed.fetch(now: start, session: URLSession(configuration: setup)), as: UTF8.self)
    }
    #expect(try await ask("200") == "https://sscweb.gsfc.nasa.gov/WS/sscr/2/locations/noaa20,noaa21,metop1b,cosmic2a,cosmic2b,cosmic2c,cosmic2d,cosmic2e,cosmic2f/20270101T145000Z,20270103T030000Z/geo/ application/json")
    for (answer, seconds) in [("429|120", 120.0), ("503|7200", 7_200), ("503|Fri, 01 Jan 2027 15:10:00 GMT", 600), ("429|0", 60), ("429|99999999999", 7 * 86_400)] {
        do {
            _ = try await ask(answer)
            Issue.record("\(answer) is no reply")
        } catch { #expect((error as? SatelliteFeed.Busy)?.seconds == seconds, "\(answer): \(error)") }
    }
    for answer in ["429", "503", "500", "404", "503|soon"] { await #expect(throws: FeedError.self) { try await ask(answer) } }
}

@MainActor @Test func theAboutWindowSaysWhatSatellitesAre() {
    let text = About.text.string
    for fact in ["not on the date of the globe", "NASA's Satellite Situation Center", "version 5.43.0", "never past the end of NASA's list", "Geostationary satellites"] { #expect(text.contains(fact), "\(fact)") }
    for name in Set(Satellite.all.map { $0.name.hasPrefix("COSMIC-2") ? "COSMIC-2" : $0.name }) { #expect(text.contains(name), "\(name)") }
}

/// The work added to each frame, with a real reply: SATELLITES_FILE=reply.json
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SATELLITES_FILE"] != nil)) func costOfSatellites() throws {
    let begun = DispatchTime.now().uptimeNanoseconds
    let tracks = try SatelliteFeed.decode(Data(contentsOf: URL(filePath: ProcessInfo.processInfo.environment["SATELLITES_FILE"]!)))
    print("COST reading \(Double(DispatchTime.now().uptimeNanoseconds - begun) / 1e6) ms")
    let marks = layer(tracks), places = PlacesLayer(pixelsPerPoint: 1)
    places.place(layout)
    var costs: [Double] = []
    for frame in 0..<14_400 {
        let time = Double(frame) / 120, moment = view(-1.5 * time), now = Date(timeIntervalSince1970: tracks[0].times[0] + 600 + time)
        places.update(longitude: moment.longitude, at: time)
        let start = DispatchTime.now().uptimeNanoseconds
        marks.update(moment, now: now, at: time, names: places.shown)
        costs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    costs.sort()
    print("COST satellites: median \(costs[7_200]) ms, 99.9% \(costs[14_385]) ms, max \(costs.last!) ms")
}

/// One request to NASA: SATELLITES_LIVE=1
@Test(.enabled(if: ProcessInfo.processInfo.environment["SATELLITES_LIVE"] != nil)) func asksNASAForSatellites() async throws {
    let now = Date.now, reply = try await SatelliteFeed.fetch(now: now), tracks = try SatelliteFeed.decode(reply)
    let known = tracks.filter { $0.place(at: now.timeIntervalSince1970) != nil }.map(\.id), hours = tracks.map { ($0.times.last! - now.timeIntervalSince1970) / 3_600 }
    print("LIVE \(reply.count) bytes, now known: \(known), hours ahead: \(hours.min()!) to \(hours.max()!)")
}
