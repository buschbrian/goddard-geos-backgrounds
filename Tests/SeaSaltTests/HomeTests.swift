import AppKit
import SaltCore
import Testing
@testable import SeaSaltBackground

private let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!
private let home = Place("Millcreek", 40.69, -111.88, isHome: true)
/// Forty characters, the widest a test needs a name to be.
private let long = "Wolverhampton Mammoth Meadows of Midwest"

/// A field with one value in one cell.
private func field(_ value: Float16, at cell: GridCell = GridCell(home), elsewhere: Float16 = 0) -> Data {
    var cells = [Float16](repeating: elsewhere, count: Int(SALT_CELLS))
    cells[cell.row * Int(SALT_COLUMNS) + cell.column] = value
    return cells.withUnsafeBytes { Data($0) }
}

@MainActor private func inFolder(_ body: @MainActor (URL) async throws -> Void) async rethrows {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}

/// A layer with these of the 240 fields. Each holds its own number at home, and a far larger one everywhere else.
@MainActor private func store(_ species: Species, in folder: URL, fields: [Int] = Array(0..<FieldWindow.count), run: Bool = false) throws -> FieldStore {
    let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
    let end = ModelStep(index: newest.index, offset: species.timeOffset), window = FieldWindow(newest: end)
    for i in fields { try store.save(field(Float16(i) / 1000, elsewhere: 8.888), for: window.oldest.advanced(by: i)) }
    if run {
        let run = ForecastRun(dayOf: end.advanced(by: 1))
        for i in 1...FieldWindow.forecastCount { try store.forecast(run)!.save(field(5), for: end.advanced(by: i)) }
    }
    return try FieldStore(species: species, folder: store.folder)
}

/// Waits for the background read, without holding the main thread.
@MainActor private func read(_ cache: HomeCache, until done: () -> Bool) async throws {
    for _ in 0..<2000 where !done() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(done(), "\(cache.values.count) values")
}

/// The grid's origin, order and edges are those of the decoded file and of the shader: row 0 at 90S, column 0 at 180W, a value at the middle of its cell.
@Test func aPlaceIsInTheCellAroundIt() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "one.f16"), last = Int(SALT_COLUMNS) - 1, top = Int(SALT_ROWS) - 1
    // Millcreek's, both sides of the date line, both poles, and one off every axis.
    for (column, row) in [(218, 523), (0, 360), (last, 360), (1, 360), (700, 0), (41, top), (0, 0), (last, top), (900, 137)] {
        let longitude = -180 + 0.3125 * Double(column), latitude = -90 + 0.25 * Double(row)
        let cells = field(0.625, at: GridCell(latitude: latitude, longitude: longitude))
        try cells.write(to: file)
        // The statistics find the planted value where this says it is.
        var stats = SaltStats()
        cells.withUnsafeBytes { salt_stats_above($0.bindMemory(to: UInt16.self).baseAddress!, 0.1, &stats) }
        #expect(Double(stats.maxLatitude) == latitude && Double(stats.maxLongitude) == longitude, "\(column) \(row): \(stats.maxLatitude) \(stats.maxLongitude)")
        for (north, east) in [(0.0, 0.0), (0.49, 0.49), (-0.49, -0.49), (0.49, -0.49), (-0.49, 0.49)] {
            let lat = min(max(latitude + north * 0.25, -90), 90), lon = (longitude + east * 0.3125 + 540).truncatingRemainder(dividingBy: 360) - 180
            #expect(HomeCache.value(in: file, of: .salt, at: GridCell(latitude: lat, longitude: lon)) == 0.625, "\(column) \(row) at \(lat), \(lon)")
        }
        for (north, east) in [(0.0, 0.51), (0.0, -0.51), (0.51, 0.0), (-0.51, 0.0)] {
            let lat = latitude + north * 0.25, lon = (longitude + east * 0.3125 + 540).truncatingRemainder(dividingBy: 360) - 180
            guard abs(lat) <= 90 else { continue }
            #expect(HomeCache.value(in: file, of: .salt, at: GridCell(latitude: lat, longitude: lon)) == 0, "\(column) \(row) outside at \(lat), \(lon)")
        }
    }
    // 180 east is 180 west.
    #expect(GridCell(latitude: 0, longitude: 180) == GridCell(latitude: 0, longitude: -180) && GridCell(latitude: 0, longitude: 179.9).column == 0)
    #expect(GridCell(latitude: 90, longitude: 0).row == top && GridCell(latitude: -90, longitude: 0).row == 0)
    #expect(HomeCache.value(in: folder.appending(path: "none.f16"), of: .salt, at: GridCell(home)) == nil)
}

@MainActor @Test func theHomeIsReadOnceForEveryFieldAndAgainWhenItMoves() async throws {
    try await inFolder { folder in
        let stored = try store(.salt, in: folder, fields: Array(0..<100) + Array(101..<240), run: true)
        let engine = Engine(stores: [stored], includesForecast: true), window = try #require(engine.window), cache = engine[.salt].home
        #expect(window.run != nil && cache === engine[.salt].home)
        cache.prepare(window, at: GridCell(home))
        #expect(cache.values.isEmpty, "nothing is read on the main thread")
        try await read(cache) { cache.values.count == 239 && cache.value(window.forecast.last!) == 5 }
        let steps = window.steps.map { $0 }
        #expect(cache.values[steps[100]] == nil && cache.values[steps[7]] == Float(Float16(0.007)) && cache.value(window.forecast[0]) == 5)
        #expect(Set(cache.values.keys).isSubset(of: Set(steps)), "no forecast field is in the 30 days")
        // A field that arrives is read, and no other again.
        let before = cache.revision
        try stored.save(field(0.5), for: steps[100])
        cache.prepare(window, at: GridCell(home))
        try await read(cache) { cache.values[steps[100]] == 0.5 }
        #expect(cache.revision == before + 1)
        // Another home starts from nothing and gets its own values.
        cache.prepare(window, at: GridCell(latitude: 0, longitude: 0))
        #expect(cache.values.isEmpty && cache.value(window.forecast[0]) == nil)
        try await read(cache) { cache.values.count == 240 }
        #expect(cache.values[steps[7]] == Float(Float16(8.888)))
        // A removed layer has nothing left.
        let other = Engine(stores: [stored, try store(.dust, in: folder, fields: [0, 1])], show: .salt)
        other[.dust].home.computeNow(try #require(other[.dust].window), at: GridCell(home))
        #expect(other[.dust].home.values.count == 2)
        try other.remove(.dust)
        #expect(other[.dust].home.values.isEmpty)
    }
}

/// A damaged field has no value at home, wherever in it the damage is, until it has been downloaded again.
@MainActor @Test func aDamagedFieldHasNoValueAtHome() async throws {
    try await inFolder { folder in
        let stored = try store(.salt, in: folder), window = FieldWindow(newest: newest), cell = GridCell(home)
        let bad = [10, 20, 30].map(window.oldest.advanced(by:))
        try field(0.01, elsewhere: .nan).write(to: stored.folder.appending(path: bad[0].fileName))
        try field(10_000).write(to: stored.folder.appending(path: bad[1].fileName))
        try field(-1).write(to: stored.folder.appending(path: bad[2].fileName))
        let cache = HomeCache(store: stored)
        cache.prepare(window, at: cell)
        try await read(cache) { cache.values.count == 237 }
        #expect(bad.allSatisfy { cache.values[$0] == nil && !stored.available.contains($0) })
        for step in bad { try stored.save(field(0.5), for: step) }
        cache.prepare(window, at: cell)
        try await read(cache) { cache.values.count == 240 }
        #expect(bad.allSatisfy { cache.values[$0] == 0.5 })
    }
}

/// A file that goes bad while the store still has it open is given up too, or it would be read again at every frame.
@MainActor @Test func aFieldThatGoesBadWhileOpenIsGivenUp() async throws {
    try await inFolder { folder in
        let stored = try store(.salt, in: folder), window = FieldWindow(newest: newest), gone = window.oldest.advanced(by: 7)
        #expect(stored.field(gone) != nil)
        try FileManager.default.removeItem(at: stored.folder.appending(path: gone.fileName))
        let cache = HomeCache(store: stored), statistics = StatsCache(store: stored)
        cache.prepare(window, at: GridCell(home))
        try await read(cache) { cache.values.count == 239 }
        #expect(!stored.available.contains(gone) && stored.field(gone) == nil)
        statistics.computeNow(window)
        #expect(statistics.values.count == 239)
    }
}

/// What was read from a field goes with it, and is read again from the one that replaces it.
@MainActor @Test func aFieldLostAfterItWasReadLeavesNothingBehind() async throws {
    try await inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true), track = engine[.salt], window = try #require(engine.window)
        let step = window.oldest.advanced(by: 50), cell = GridCell(home)
        track.statistics.computeNow(window)
        track.home.computeNow(window, at: cell)
        #expect(track.home.values.count == 240 && track.statistics.values.count == 240)
        for id in [FieldID(step: step), window.forecast[3]] {
            #expect(track.home.value(id) != nil && track.statistics.value(id) != nil)
            try field(.nan).write(to: try #require(track.store.file(id)))
            track.store.recheck(id)
            #expect(track.home.value(id) == nil && track.statistics.value(id) == nil && track.home.values.count == 239)
        }
        try track.store.save(field(0.5), for: step)
        track.home.prepare(window, at: cell)
        try await read(track.home) { track.home.values[step] == 0.5 }
    }
}

/// Another whole field in the place of one that was read, put there by something else or saved again.
@MainActor @Test func aReplacedFieldIsReadAgain() async throws {
    try await inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true), track = engine[.salt], window = try #require(engine.window), cell = GridCell(home)
        @MainActor func prepare() {
            track.statistics.prepare(window)
            track.home.prepare(window, at: cell)
        }
        prepare()
        try await read(track.home) { track.home.values.count == 240 && track.statistics.values.count == 240 && track.statistics.value(window.forecast.last!) != nil && track.home.value(window.forecast.last!) != nil }
        for (i, id) in [FieldID(step: window.oldest.advanced(by: 50)), window.forecast[3]].enumerated() {
            let old = try #require(track.statistics.value(id)).max
            try field(0.5, elsewhere: 2).write(to: try #require(track.store.file(id)), options: .atomic)
            #expect(track.store.field(id) != nil)
            #expect(track.home.value(id) != nil && track.statistics.value(id) != nil, "the old numbers stay until the new ones are here")
            prepare()
            try await read(track.home) { track.home.value(id) == 0.5 && track.statistics.value(id).map { $0.max != old } == true }
            try (i == 0 ? track.store : try #require(track.store.forecast(window.run!))).save(field(0.25), for: id.step)
            prepare()
            try await read(track.home) { track.home.value(id) == 0.25 && track.statistics.value(id)?.max == 0.25 }
        }
        // Read again from the same file, nothing changes.
        let before = (track.home.revision, track.statistics.revision)
        track.store.keepOpen([])
        #expect(track.store.field(window.oldest.advanced(by: 60)) != nil)
        prepare()
        try await Task.sleep(for: .milliseconds(200))
        #expect(track.home.revision == before.0 && track.statistics.revision == before.1)
    }
}

@MainActor @Test func aFieldLostWhileItIsReadLeavesNothingBehind() async throws {
    try await inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder)]), track = engine[.salt], window = try #require(engine.window)
        let id = FieldID(step: window.oldest.advanced(by: 50))
        track.home.prepare(window, at: GridCell(home))
        track.statistics.prepare(window)
        // Nothing read can arrive before this, as both are on the main actor.
        track.store.onLoss(id)
        try await read(track.home) { track.home.values.count >= 239 }
        while track.statistics.values.count < 239 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(track.home.value(id) == nil && track.statistics.value(id) == nil)
        #expect(track.home.values.count == 239 && track.statistics.values.count == 239)
    }
}

/// So its first picture says the value, not that there is none.
@MainActor @Test func theNextLayersValuesAreReadBeforeItShows() async throws {
    try await inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder), try store(.dust, in: folder)], show: .salt)
        engine.homeCell = GridCell(home)
        engine.show = .dust
        #expect(engine.layers == [.salt])
        try await read(engine[.dust].home) { engine[.dust].home.values.count == 240 }
    }
}

@MainActor @Test func theWordsAtHomeAreMadeOnceForEachField() async throws {
    try await inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder)]), window = try #require(engine.window)
        engine[.salt].home.computeNow(window, at: GridCell(home))
        // Three fields at 60 frames a second, on two screens. Each has another value.
        engine.seek(100.6 / Double(window.intervals))
        var seen: [String] = []
        for i in 0...180 {
            for _ in 0..<2 {
                let note = try #require(engine.homeNote(engine.advance(to: Double(i) / 60), at: home))
                if seen.last != note.text { seen.append(note.text) }
            }
        }
        #expect(seen.count >= 3 && engine.homeWords.made == seen.count, "\(seen), \(engine.homeWords.made)")
        // A field that is lost is a dash at once.
        let id = window.shown(at: engine.phase)
        engine[.salt].home.forget(id)
        #expect(engine.homeNote(engine.advance(to: 3), at: home)?.text == "—" && engine.homeWords.made == seen.count + 1)
    }
}

@MainActor @Test func theValueUnderTheNameIsThatOfTheDate() async throws {
    try await inFolder { folder in
        let cell = GridCell(home)
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true), window = try #require(engine.window)
        engine.seek(100.2 / Double(window.intervals))
        var moment = engine.advance(to: 0)
        #expect(engine.homeNote(moment, at: home)?.text == "—", "not yet read")
        engine[.salt].home.computeNow(window, at: cell)
        let note = try #require(engine.homeNote(moment, at: home))
        #expect(note.text == "0.100" && note.widest == "0.250" && note.strength == 1, "\(note)")
        engine.seek(0.95)
        moment = engine.advance(to: 0)
        #expect(moment.run != nil && engine.homeNote(moment, at: home)?.text == "5.00", "a forecast, with the word on screen")

        let gap = folder.appending(path: "gap")
        let both = Engine(stores: [try store(.salt, in: gap), try store(.dust, in: gap, fields: Array(0..<50) + Array(52..<240))], show: .together), shared = try #require(both.window)
        both.seek(50.2 / Double(shared.intervals))
        for layer in [Species.salt, .dust] { both[layer].home.computeNow(shared, at: cell) }
        #expect(both.homeNote(both.advance(to: 0), at: home)?.text == "Sea salt 0.050 · Dust —")

        for (species, show, value) in [(Species.vapor, Show.vapor, "0.1 kg/m²"), (.rain, .rain, "0.10 mm/h")] {
            let engine = Engine(stores: [try store(species, in: folder)], show: show), window = try #require(engine.window)
            engine.seek(100.2 / Double(window.intervals))
            engine[species].home.computeNow(window, at: cell)
            #expect(engine.homeNote(engine.advance(to: 0), at: home)?.text == value)
        }
        let empty = Engine(stores: [try FieldStore(species: .salt, folder: folder.appending(path: "none"))])
        #expect(empty.homeNote(empty.advance(to: 0), at: home) == nil, "nothing while the first load waits")
    }
}

@MainActor private func city(_ places: PlacesLayer) -> [CALayer] { (places.sublayers ?? []).filter { !$0.isHidden && $0.bounds.width > 20 } }

/// The name stands over the value in one box, and that box is what other names give way to.
@MainActor @Test func theValueStandsUnderTheNameAndTakesItsRoom() throws {
    let layout = Layout(size: CGSize(width: 1800, height: 1169), free: CGRect(x: 0, y: 70, width: 1800, height: 1065))
    for latitude in [40.69, -33.9] {
        let places = PlacesLayer(pixelsPerPoint: 2, look: Style(tilt: Tilt.south.showing(latitude: latitude)), own: [Place("Millcreek", latitude, -111.88, isHome: true)], cities: .own)
        places.place(layout)
        places.update(longitude: -111)
        let alone = try #require(places.shown.first)
        places.note = .init(text: "0.041", widest: "0.250", strength: 1)
        places.update(longitude: -111)
        let both = try #require(places.shown.first), lines = city(places).sorted { $0.position.y > $1.position.y }
        #expect(both.box.height > alone.box.height + 10 && both.opacity == 1 && lines.count == 2, "\(lines.count)")
        #expect(lines[0].position.y > lines[1].position.y + 8, "the name is on top")
        #expect(lines.allSatisfy { both.box.insetBy(dx: -3, dy: -3).contains($0.frame) }, "\(lines.map(\.frame)) in \(both.box)")
        // The box grows away from the dot.
        #expect(latitude > 0 ? both.box.minY == alone.box.minY : both.box.maxY == alone.box.maxY)
        places.note = nil
        places.update(longitude: -111)
        #expect(city(places).count == 1 && places.shown.first?.box == alone.box)
    }
    // A city clear of the name alone gives way to the value.
    for cities in [false, true] {
        let places = PlacesLayer(pixelsPerPoint: 2, look: Style(tilt: .equator), own: [Place("Home", 5, 0, isHome: true), Place("Near", 10.1, 0)], cities: .own)
        places.place(layout)
        if cities { places.note = .init(text: "Sea salt 0.041 · Dust 0.012", widest: "Sea salt 0.250 · Dust 1.000", strength: 1) }
        places.update(longitude: 0)
        #expect(places.shown.contains { $0.name == "Near" && $0.opacity > 0.9 } != cities, "\(places.shown.map { ($0.name, $0.box) })")
    }
}

/// With two layers, the widest value, large words, small globes and upright screens: the value never costs the name its place. Usual
/// city names always have room for both, and one of 40 characters has at the usual sizes.
/// Seen from the south the value has no room under a northern home. On a visit the city is in the middle, so it has.
@MainActor @Test func aVisitShowsTheValueFromAnyView() {
    for tilt in Tilt.allCases {
        let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: tilt), own: [home], cities: .standard)
        places.place(Layout(size: CGSize(width: 1800, height: 1169), free: CGRect(x: 0, y: 70, width: 1800, height: 1065)))
        places.note = .init(text: "0.001", widest: "0.250", strength: 1)
        for time in [-2, -1.5, -1] { places.update(longitude: home.longitude, view: Flight.View(place: home), at: time) }
        #expect(city(places).contains { $0.contents != nil && abs($0.position.y - places.shown[0].box.minY) < 14 && $0.opacity == 1 } && places.shown[0].name == home.name, "\(tilt)")
        #expect(places.shown[0].box.height > 30, "the name and the value")
        // On the way back the name fades where it stands, with its value.
        places.update(longitude: home.longitude, view: Flight.View(place: home, share: 0.95, isLeaving: true, isMoving: true), at: -0.98)
        places.update(longitude: home.longitude, view: Flight.View(place: home, share: 0.95, isLeaving: true, isMoving: true), at: -0.96)
        let leaving = places.shown.first { $0.name == home.name }
        #expect(leaving.map { $0.box.height > 30 && $0.opacity > 0 && $0.opacity < 1 } ?? false, "\(tilt): \(String(describing: leaving))")
    }
}

@MainActor @Test func theValueNeverHidesTheName() {
    #expect(long.count == 40)
    let sizes = [CGSize(width: 1280, height: 800), CGSize(width: 1800, height: 1169), CGSize(width: 3440, height: 1440), CGSize(width: 1080, height: 1920), CGSize(width: 1440, height: 2560)]
    let note = PlacesLayer.Note(text: "Sea salt 8.888 · Dust 8.888", widest: "Sea salt 0.250 · Dust 1.000", strength: 1)
    for size in sizes {
        for (name, latitude) in ["Millcreek", long].flatMap({ name in stride(from: -90.0, through: 90, by: 5).map { (name, $0) } }) {
            for arrangement in [Arrangement(), Arrangement(globe: .small), Arrangement(text: .large), Arrangement(text: .large, globe: .small)] {
                let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: Tilt.south.showing(latitude: latitude)), own: [Place(name, latitude, 20, isHome: true)], cities: .own)
                places.place(Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104), arrangement: arrangement))
                places.update(longitude: 20)
                let alone = places.shown.first?.opacity ?? 0
                places.note = note
                places.update(longitude: 20)
                #expect(places.shown.first?.opacity ?? 0 >= alone, "\(name) \(size) \(latitude) \(arrangement)")
                if name != long || arrangement == Arrangement() { #expect(city(places).count == 2, "\(name) \(size) \(latitude) \(arrangement)") }
            }
        }
    }
}

@MainActor private func words(_ panels: PanelsLayer) -> [CATextLayer] {
    (panels.sublayers ?? []).flatMap { $0.sublayers ?? [] }.compactMap { $0 as? CATextLayer }.filter { !$0.isHidden && $0.fontSize == 12 || $0.fontSize == 13 }
}
@MainActor private func lines(_ panels: PanelsLayer) -> [CAShapeLayer] {
    (panels.sublayers ?? []).flatMap { $0.sublayers ?? [] }.compactMap { $0 as? CAShapeLayer }.filter { !$0.isHidden && $0.path != nil }
}
private func pieces(_ path: CGPath) -> Int {
    var count = 0
    path.applyWithBlock { if $0.pointee.type == .moveToPoint { count += 1 } }
    return count
}

@MainActor @Test func theChartDrawsTheHomeUnlessTheGlobalMeanIsChosen() async throws {
    try await inFolder { folder in
        let size = CGSize(width: 1800, height: 1169), free = CGRect(x: 0, y: 70, width: size.width, height: size.height - 104)
        let engine = Engine(stores: [try store(.salt, in: folder, fields: Array(0..<100) + Array(101..<240), run: true)], includesForecast: true), window = try #require(engine.window)
        engine.seek(0.4)
        let moment = engine.advance(to: 0), statistics = [engine.statistics], homes = [engine[.salt].home]
        engine.statistics.computeNow(window)
        homes[0].computeNow(window, at: GridCell(home))
        for (chart, place, heading) in [(ChartSubject.home, Optional(home), "MILLCREEK, "), (.global, home, "GLOBAL MEAN, "), (.home, nil, "GLOBAL MEAN, ")] {
            let panels = PanelsLayer(pixelsPerPoint: 2, home: place)
            panels.place(Layout(size: size, free: free, arrangement: Arrangement(chart: chart)))
            panels.update(moment, stats: statistics, homes: homes)
            let all = words(panels).compactMap { $0.string as? String }, isHome = heading.hasPrefix("M")
            #expect(all.contains { $0.hasPrefix(heading) }, "\(chart): \(all)")
            // Its own scale, from its own values. The forecast's 5 is not among them.
            #expect(all.contains("0.000 to 0.239") == isHome, "\(all)")
            let line = try #require(lines(panels).first)
            #expect(line.strokeColor == Theme.night.home ? isHome : !isHome)
            #expect(pieces(line.path!) == 2, "the missing field stays a gap")
            #expect(line.path!.boundingBox.maxX <= panels.sparkline.width * window.boundary + 0.5, "no forecast in the line")
        }
    }
}

/// A long name gives way to the range, also with large words and on upright screens.
@MainActor @Test func aLongNameLeavesRoomForTheRange() async throws {
    try await inFolder { folder in
        for show in [Show.vapor, .together] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show), window = try #require(engine.window)
            engine.seek(0.4)
            let place = Place(long, 40.69, -111.88, isHome: true)
            for layer in show.species { engine[layer].home.computeNow(window, at: GridCell(place)) }
            for size in [CGSize(width: 1280, height: 800), CGSize(width: 1800, height: 1169), CGSize(width: 1080, height: 1920)] {
                for arrangement in [Arrangement(), Arrangement(text: .large)] {
                    let panels = PanelsLayer(pixelsPerPoint: 2, home: place)
                    panels.place(Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104), arrangement: arrangement))
                    panels.update(engine.advance(to: 0), stats: show.species.map { engine[$0].statistics }, homes: show.species.map { engine[$0].home })
                    let all = words(panels), heading = try #require(all.first { ($0.string as? String)?.hasPrefix("WOLVER") == true })
                    let range = try #require(all.first { ($0.string as? String)?.wholeMatch(of: #/(Both )?<?[\d.]+ to .*/#) != nil })
                    #expect((heading.string as! String).contains("…, 30 DAYS"), "\(heading.string!)")
                    #expect(heading.frame.minX >= -1 && heading.frame.maxX + 8 <= range.frame.minX && range.frame.maxX <= Layout.labelWidth + 2, "\(show) \(size): \(heading.frame) \(range.frame)")
                    #expect(lines(panels).count == show.species.count)
                    if show == .together { #expect(lines(panels)[0].strokeColor != lines(panels)[1].strokeColor) }
                }
            }
        }
    }
}

@MainActor @Test func theChartAndTheValueAreChosenInTheMenu() async throws {
    try await inFolder { folder in
        let engine = Engine(stores: try Species.allCases.map { try FieldStore(species: $0, folder: folder.appending(path: $0.folderName)) })
        @MainActor func every(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + every($0.submenu?.items ?? []) } }
        @MainActor func charts(_ contents: MenuContents) -> [NSMenuItem] { every(contents.items()).filter { $0.action == #selector(App.setChart) } }
        var contents = MenuContents(engine: engine, own: [Place("Murray", 40.67, -111.89)])
        #expect(charts(contents).isEmpty && !every(contents.items()).contains { $0.title == "Value at Home" || $0.title == "Chart Shows" }, "nothing without a home")
        contents.own = [home, Place("Murray", 40.67, -111.89)]
        #expect(charts(contents).map(\.title) == ["Global Mean", "Home City"] && charts(contents).map(\.state) == [.off, .on])
        let values = every(contents.items()).filter { $0.action == #selector(App.toggleHomeValue) }
        #expect(values.map(\.title) == ["Value at Home"] && values[0].state == .on)
        #expect(values[0].menu?.items.map(\.title) == ["Fly Here", "Home City", "Value at Home", "Remove Millcreek"])
        contents.showsHomeValue = false
        contents.arrangement = Arrangement(chart: .global)
        #expect(every(contents.items()).first { $0.action == #selector(App.toggleHomeValue) }?.state == .off && charts(contents).map(\.state) == [.on, .off])
        let name = settingsName(), settings = UserDefaults(suiteName: name)!
        defer { settings.removePersistentDomain(forName: name) }
        #expect(Arrangement(in: settings).chart == .home)
        Arrangement(chart: .global).save(in: settings)
        #expect(Arrangement(in: settings).chart == .global)
    }
}

@MainActor @Test func theAboutWindowSaysWhatTheValueAtHomeIs() {
    for fact in ["a cell about 17 miles across", "not a measurement", "not air quality advice", "whole column of air, not what is at the ground"] { #expect(About.text.string.contains(fact), "\(fact)") }
}

@Test func aSmallValueNeverReadsAsNothing() {
    #expect(Species.rain.here(0.04) == "0.04" && Species.rain.here(0.004) == "<0.01" && Species.rain.here(0) == "0.00" && Species.rain.here(12.34) == "12.3")
    #expect(Species.salt.here(0.0004) == "<0.001" && Species.salt.here(0.0123) == "0.012" && Species.vapor.here(8.25) == "8.2")
    let seen = Species.observedRain
    #expect(seen.here(0) == "under 0.1" && seen.here(0.004) == "under 0.1" && seen.here(0.04) == "0.04" && seen.here(2) == "2.00")
}

/// NASA's pictures of IMERG are clear below 0.1 mm/h, and beyond 60° also where there is no estimate.
@MainActor @Test func aClearSkyIsNeverNoughtInTheSatelliteLayer() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    for (latitude, rate, expected) in [(40.69, 0, "under 0.1 mm/h"), (60, 0, "under 0.1 mm/h"), (-60, 1.5, "1.50 mm/h"), (64.15, 0, "—"), (64.15, 1.5, "—"), (-60.25, 0, "—"), (60.1, 1.5, "—"), (-60.1, 1.5, "—"), (59.9, 1.5, "1.50 mm/h")] as [(Double, Float16, String)] {
        let store = try FieldStore(species: .observedRain, folder: folder), newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!
        let field = [Float16](repeating: rate, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, home = Place("Home", latitude, -111.88, isHome: true)
        for i in 0..<FieldWindow.count { try store.save(field, for: FieldWindow(newest: newest).oldest.advanced(by: i)) }
        let engine = Engine(stores: [store], show: .observedRain), window = try #require(engine.window), moment = engine.advance(to: 0), cache = engine[.observedRain].home
        cache.computeNow(window, at: GridCell(home))
        #expect(engine.homeNote(moment, at: home)?.text == expected, "\(latitude) \(rate)")
        #expect(cache.values.count == (expected == "—" ? 0 : 240), "the line in the chart")
    }
}

/// A city with dry hours keeps its name beside the range.
@MainActor @Test func aDryFieldLeavesRoomForTheName() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!, city = Place("Salt Lake City", 40.76, -111.89, isHome: true)
    for (wettest, expected) in [(0, "under 0.1 mm/h"), (0.004, "under 0.1 mm/h"), (0.04, "peak 0.04+ mm/h"), (2.5, "up to 2.50 mm/h")] as [(Float16, String)] {
        let store = try FieldStore(species: .observedRain, folder: folder.appending(path: "\(wettest)"))
        for i in 0..<FieldWindow.count {
            let field = [Float16](repeating: i == 7 ? wettest : 0, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }
            try store.save(field, for: FieldWindow(newest: newest).oldest.advanced(by: i))
        }
        let engine = Engine(stores: [store], show: .observedRain), window = try #require(engine.window), panels = PanelsLayer(pixelsPerPoint: 2, home: city)
        engine[.observedRain].home.computeNow(window, at: GridCell(city))
        panels.place(Layout(size: CGSize(width: 1800, height: 1169), free: CGRect(x: 0, y: 70, width: 1800, height: 1065)))
        panels.update(engine.advance(to: 0), stats: [engine.statistics], homes: [engine[.observedRain].home])
        let all = words(panels).compactMap { $0.string as? String }
        #expect(all.contains(expected) && all.contains("SALT LAKE CITY, 30 DAYS"), "\(all)")
    }
}

/// Too far north or south for the satellite layer's numbers, the chart says why it is empty.
@MainActor @Test func aHomeBeyondTheEstimateSaysWhy() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!, store = try FieldStore(species: .observedRain, folder: folder)
    let field = [Float16](repeating: 1, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }
    // Also while the first fields are still arriving.
    for count in [30, 240] {
        for i in 0..<count { try store.save(field, for: FieldWindow(newest: newest).oldest.advanced(by: i)) }
        for (name, latitude, reason) in [("Anchorage", 61.22, "No estimate past 60° N"), ("Rothera Station", -67.57, "No estimate past 60° S"), ("Near the Edge", 60.1, "No estimate past 60° N")] {
            let engine = Engine(stores: [try FieldStore(species: .observedRain, folder: folder)], show: .observedRain), window = try #require(engine.window), place = Place(name, latitude, -68.1, isHome: true)
            engine.seek(0.95)
            engine[.observedRain].home.computeNow(window, at: GridCell(place))
            for size in [CGSize(width: 1512, height: 982), CGSize(width: 900, height: 1440)] {
                let panels = PanelsLayer(pixelsPerPoint: 2, home: place)
                panels.place(Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104)))
                panels.update(engine.advance(to: 0), stats: [engine.statistics], homes: [engine[.observedRain].home])
                let all = words(panels).compactMap { $0.string as? String }
                #expect(all.contains(name.uppercased()) && all.contains(reason) && !all.contains { $0.contains("FIELDS") }, "\(all)")
                #expect(lines(panels).isEmpty)
            }
        }
    }
}

/// Near the edge of the globe a name is faint, also in the second after a visit.
@MainActor @Test func aNameNearTheEdgeStaysFaintAfterAVisit() {
    let home = Place("Home", 0, 0, isHome: true)
    var faint = 0
    for longitude in stride(from: 60.0, to: 90, by: 0.25) {
        func layer() -> PlacesLayer {
            let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: .equator), own: [home], cities: .own)
            places.place(Layout(size: CGSize(width: 1512, height: 982), free: CGRect(x: 0, y: 70, width: 1512, height: 875)))
            return places
        }
        func strength(_ places: PlacesLayer) -> Double { places.shown.first?.opacity ?? 0 }
        let usual = layer(), visited = layer()
        usual.update(longitude: longitude, at: 0)
        let most = strength(usual)
        guard most > 0.05, most < 0.9 else { continue }
        faint += 1
        for i in 0...40 { visited.update(longitude: longitude, view: Flight.View(place: home, share: 0, zoom: 1, isLeaving: true), at: Double(i) / 30) }
        visited.update(longitude: longitude, at: 41.0 / 30)
        #expect(strength(visited) <= most + 0.001, "\(longitude): \(strength(visited)) of \(most)")
    }
    #expect(faint > 0)
}

/// The chart shows the home's line whether or not the names of cities are on the globe, in a saved picture as on the desktop.
@MainActor @Test func aPictureKeepsTheHomesChartWithoutCityNames() async throws {
    try await inFolder { folder in
        let stored = try store(.salt, in: folder), out = folder.appending(path: "out.png"), at = ["--home", "40.69,-111.88=Millcreek"]
        @MainActor func picture(_ more: [String]) throws -> Data {
            try snapshot([out.path, "1512x982@1", "0.5", stored.folder.path, "--no-places"] + more)
            return try Data(contentsOf: out)
        }
        let world = try picture([])
        #expect(try picture(at) != world && picture(at + ["--chart", "global"]) == world)
    }
}
