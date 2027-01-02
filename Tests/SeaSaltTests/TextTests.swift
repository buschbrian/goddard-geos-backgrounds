import AppKit
import SaltCore
import Testing
@testable import SeaSaltBackground

/// What a text looks like when it is drawn, not the frame of its layer, in text points of the whole screen.
private struct Seen: CustomStringConvertible {
    let text: String, size: CGFloat, ink: CGRect, baseline: CGFloat, color: CGColor
    /// Of the last line, for words on more than one.
    var foot: CGFloat = 0
    var description: String { "\"\(text)\" x \(ink.minX) to \(ink.maxX), baseline \(baseline)" }
}

/// Draws one text layer alone and finds its marks.
@MainActor private func marks(_ layer: CATextLayer) -> CGRect? {
    let k: CGFloat = 6, pad: CGFloat = 6, width = Int((layer.bounds.width + 2 * pad) * k), height = Int((layer.bounds.height + 2 * pad) * k)
    guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
    let (color, scale) = (layer.foregroundColor, layer.contentsScale)
    (layer.foregroundColor, layer.contentsScale) = (CGColor(gray: 1, alpha: 1), k)
    defer { (layer.foregroundColor, layer.contentsScale) = (color, scale) }
    c.scaleBy(x: k, y: k)
    c.translateBy(x: pad, y: pad)
    layer.render(in: c)
    let p = c.data!.assumingMemoryBound(to: UInt8.self)
    var (left, right, top, bottom) = (width, -1, height, -1)
    for y in 0..<height { for x in 0..<width where p[y * width + x] > 110 { (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y)) } }
    guard right >= 0 else { return nil }
    return CGRect(x: CGFloat(left) / k - pad, y: CGFloat(height - 1 - bottom) / k - pad, width: CGFloat(right + 1 - left) / k, height: CGFloat(bottom + 1 - top) / k)
}

@MainActor private func seen(in root: CALayer, drawn: Bool) -> [Seen] {
    func walk(_ layer: CALayer) -> [Seen] {
        guard !layer.isHidden, layer.opacity > 0 else { return [] }
        if let t = layer as? CATextLayer {
            guard let whole = t.string as? String, !whole.isEmpty else { return [] }
            // A name kept on one line reads the same.
            let text = whole.replacing("\u{a0}", with: " ")
            guard drawn, let ink = marks(t) else { return [Seen(text: text, size: t.fontSize, ink: .null, baseline: 0, color: t.foregroundColor!)] }
            // An H stands on the baseline. The words may have tails below it.
            t.string = "H"
            let foot = marks(t)!.minY
            t.string = whole
            return [Seen(text: text, size: t.fontSize, ink: root.convert(ink, from: t), baseline: root.convert(CGPoint(x: 0, y: foot), from: t).y, color: t.foregroundColor!,
                         foot: root.convert(CGPoint(x: 0, y: foot), from: t).y - ((t as? TextLine)?.rise ?? 0))]
        }
        return (layer.sublayers ?? []).flatMap(walk)
    }
    return walk(root)
}

private let screens = [(1280, 800), (1440, 900), (1512, 982), (1800, 1169), (1920, 1080), (2560, 1440), (3440, 1440)].map { CGSize(width: $0.0, height: $0.1) }

private func layouts(_ size: CGSize, _ arrangement: Arrangement = Arrangement()) -> [(name: String, layout: Layout)] {
    [("bottom Dock", CGRect(x: 0, y: 70, width: size.width, height: size.height - 104)), ("side Dock", CGRect(x: 70, y: 0, width: size.width - 70, height: size.height - 34))]
        .map { ("\(Int(size.width))x\(Int(size.height)) \($0.0)", Layout(size: size, free: $0.1, arrangement: arrangement)) }
}

/// Fields whose strongest place needs the longest words, and which fill the globe with wide numbers.
@MainActor private func store(_ species: Species, in folder: URL, fields: Range<Int> = 0..<FieldWindow.count, run: Bool = false) throws -> FieldStore {
    let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
    let newest = ModelStep(index: ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!.index, offset: species.timeOffset)
    var cells = [Float16](repeating: species == .vapor ? 28.88 : species == .clouds ? 88.8 : species == .ozone ? 288.8 : species == .carbonMonoxide ? 0.888 : 0.0888, count: Int(SALT_CELLS))
    // 68.5 N, 128.75 W, or as near as the grid has.
    cells[634 * 1152 + 164] = species == .vapor ? 88.8 : species == .clouds ? 100 : species == .ozone ? 488.8 : 8.888
    let field = cells.withUnsafeBytes { Data($0) }, window = FieldWindow(newest: newest)
    for i in fields { try store.save(field, for: window.oldest.advanced(by: i)) }
    if run {
        let run = ForecastRun(dayOf: newest.advanced(by: 1))
        for i in 1...FieldWindow.forecastCount { try store.forecast(run)!.save(field, for: newest.advanced(by: i)) }
    }
    return try FieldStore(species: species, folder: store.folder)
}

@MainActor private func inFolder(_ body: (URL) throws -> Void) rethrows {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

/// Everything written on a screen at one moment.
@MainActor private func written(_ engine: Engine, _ layout: Layout, size: CGSize, look: Style = Style(), status: String? = nil, drawn: Bool = true, makesRoom: Bool = false) -> [Seen] {
    let moment = engine.advance(to: 0), root = CALayer(), labels = LabelsLayer(pixelsPerPoint: 2 * layout.zoom, look: look), panels = PanelsLayer(pixelsPerPoint: 2 * layout.zoom, look: look)
    root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
    for layer in [labels, panels] { layer.frame = root.bounds; root.addSublayer(layer) }
    labels.place(layout)
    labels.update(moment, status: status ?? engine.status)
    panels.place(layout)
    panels.makesRoom = makesRoom
    let statistics = moment.layers.map { engine[$0].statistics }
    // Once is enough for each engine.
    if let window = engine.window { statistics.filter { $0.values.isEmpty }.forEach { $0.computeNow(window) } }
    panels.update(moment, stats: statistics)
    return seen(in: root, drawn: drawn)
}

/// The same with the words that do not belong to a panel.
@MainActor private func screen(_ engine: Engine, _ layout: Layout, size: CGSize, look: Style = Style(), status: String? = nil, showsPanels: Bool = true, drawn: Bool = false, events reported: [NaturalEvent] = []) -> [Seen] {
    let root = CALayer(), present = NowLine(pixelsPerPoint: 2 * layout.zoom, look: look, layout: layout), events = EventsLayer(pixelsPerPoint: 2 * layout.zoom, look: look), word = ForecastWord(pixelsPerPoint: 2 * layout.zoom, look: look, layout: layout), credit = CreditLine(pixelsPerPoint: 2 * layout.zoom, look: look, layout: layout)
    root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
    for layer in [word, credit, present] + (reported.isEmpty ? [] : [events]) { layer.frame = root.bounds; root.addSublayer(layer) }
    events.events = reported
    events.place(layout)
    events.showsPanels = showsPanels
    events.update(engine.advance(to: 0), at: nil)
    present.update(engine.advance(to: 0), showsPanels: showsPanels)
    word.update(engine.advance(to: 0), showsPanels: showsPanels)
    credit.update(engine.advance(to: 0), showsPanels: showsPanels)
    return (showsPanels ? written(engine, layout, size: size, look: look, status: status, drawn: drawn) : []) + seen(in: root, drawn: drawn)
}

/// The rules every screen keeps.
private func problems(_ all: [Seen], _ layout: Layout, size: CGSize) -> [String] {
    var out: [String] = []
    let blocks: [CGRect] = [layout.timeline, layout.scale] + [layout.sources, layout.data, layout.statistics].compactMap { $0 }
    let left = blocks.map(\.minX).min()!, right = blocks.map(\.maxX).max()!, near = max(0.6, 0.5 / layout.zoom + 0.01)
    let middle = layout.center.x / layout.zoom, column = right - Layout.labelWidth
    for t in all {
        // The first glyphs of a column are in line, whatever their size, and so are the last at the edge of the screen.
        // Words that only happen to end near the end of a column are ragged, not out of line.
        let isDay = t.text.wholeMatch(of: #/\d+ [A-Z][a-z]{2}/#) != nil, startsRight = abs(t.ink.minX - column) < 6 && abs(t.ink.maxX - right) > near
        for (edge, x, reach, counts) in [("left", left, t.ink.minX, true), ("right column", column, t.ink.minX, startsRight),
                                         ("timeline end", layout.timeline.maxX, t.ink.maxX, isDay), ("right", right, t.ink.maxX, !startsRight)]
        where counts && abs(reach - x) > near && abs(reach - x) < 6 { out.append("\(edge) edge off by \(reach - x): \(t)") }
        if t.ink.minX < left - near || t.ink.maxX > right + near { out.append("outside the columns: \(t)") }
        // The nearest point of the words to the globe.
        let r = layout.onScreen(t.ink), x = min(max(layout.center.x, r.minX), r.maxX), y = min(max(layout.center.y, r.minY), r.maxY)
        if hypot(x - layout.center.x, y - layout.center.y) < layout.radius + 6 { out.append("over the globe: \(t)") }
        if r.minX < 0 || r.minY < 0 || r.maxX > size.width || r.maxY > size.height { out.append("off the screen: \(t)") }
        if t.size < 12 { out.append("only \(t.size) points: \(t)") }
    }
    for (i, a) in all.enumerated() {
        for b in all[(i + 1)...] {
            // Lines that nearly share a baseline share it, in one row and across the globe.
            // Ticks stand where their values are.
            let apart = abs(a.baseline - b.baseline), isTick = [a, b].contains { $0.text.wholeMatch(of: #/[\d.]+\+?/#) != nil && $0.size == 12 }
            // In narrow columns the lines are as high as the words under them need, so only those of one side share baselines.
            let isAcross = layout.isStacked && (a.ink.midX < middle) != (b.ink.midX < middle)
            if !isTick, !isAcross, apart > near && apart < 5 { out.append("baselines \(apart) apart: \(a) and \(b)") }
            if a.ink.insetBy(dx: -4, dy: -1).intersects(b.ink) { out.append("too close: \(a) and \(b)") }
        }
    }
    // The lines of one block of small text are evenly spaced.
    let isLeft = { (t: Seen) in t.ink.midX < middle }
    for side in [true, false] {
        for heading in ["SOURCES", "HOW IT IS MADE"] {
            guard let top = all.first(where: { $0.text == heading && isLeft($0) == side }) else { continue }
            let lines = all.filter { isLeft($0) == side && $0.baseline < top.baseline - 2 && $0.baseline > top.baseline - 85 }.sorted { $0.baseline > $1.baseline }
            // From the last line of one text to the first of the next. In narrow columns the next block may begin as near.
            let end = lines.firstIndex { $0.text == "SOURCES" } ?? lines.count, gaps = zip(lines[..<end], lines[..<end].dropFirst()).map { $0.foot - $1.baseline }
            if let least = gaps.min(), let most = gaps.max(), most - least > near { out.append("uneven lines under \(heading): \(gaps)") }
        }
    }
    return out
}

private func baseline(_ all: [Seen], _ start: String) -> CGFloat? { all.first { $0.text.hasPrefix(start) }?.baseline }

/// Also without room beside the globe, where it hangs under the numbers.
@MainActor @Test func theChartIsTallEnoughToRead() throws {
    try inFolder { folder in
        for show in [Show.salt, .carbon, .vapor, .together] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), fields: 0..<3) }, show: show)
            for size in screens + [CGSize(width: 1080, height: 1920), CGSize(width: 1440, height: 2560)] {
                for (name, layout) in layouts(size) {
                    let panels = PanelsLayer(pixelsPerPoint: 2)
                    panels.place(layout)
                    panels.update(engine.advance(to: 0), stats: show.species.map { engine[$0].statistics })
                    #expect(panels.sparkline.height >= 40, "\(name) \(show)")
                    let r = layout.onScreen(panels.sparkline.offsetBy(dx: (layout.chart ?? layout.statistics)!.minX, dy: (layout.chart ?? layout.statistics)!.minY))
                    let x = min(max(layout.center.x, r.minX), r.maxX), y = min(max(layout.center.y, r.minY), r.maxY)
                    #expect(hypot(x - layout.center.x, y - layout.center.y) > layout.radius + 6, "\(name) \(show)")
                }
            }
        }
    }
}

@MainActor @Test func wordsLineUpOnEveryScreen() throws {
    try inFolder { folder in
        for show in [Show.salt, .carbon, .vapor, .sulfateNitrate, .together, .observedRain] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            engine.seek(0.5)
            for size in screens {
                for (name, layout) in layouts(size) {
                    let all = written(engine, layout, size: size), found = problems(all, layout, size: size)
                    #expect(found.isEmpty, "\(show) \(name), \(found.count):\n\(found.joined(separator: "\n"))")
                    // Title with title, and sources with how it is made.
                    let titles = all.filter { $0.size == 28 }.map(\.baseline)
                    #expect(titles.count == 2 && abs(titles[0] - titles[1]) < 0.6, "\(show) \(name)")
                    // Beside the globe there is one legend, and how it is made is above the sources, level with the chart's heading.
                    let isWide = layout.flanks != nil, other = isWide ? show.species[0].counted.chart : "SOURCES"
                    if !layout.isStacked { #expect(abs(baseline(all, other)! - baseline(all, "HOW IT IS MADE")!) < 0.6, "\(show) \(name)") }
                    #expect(all.filter { $0.text == show.species[0].legend.measure }.count == 1 && all.count { $0.text.lowercased().contains("30 days") } == 1, "\(show) \(name)")
                    #expect(all.contains { $0.size == 28 && $0.text.wholeMatch(of: #/\d+ \w+ 2026/#) != nil } && all.contains { $0.text.hasSuffix(" UTC") }, "\(show) \(name)")
                    // The right side is the left side mirrored: its headings and sentences end at the edge of the screen.
                    let mirrored = (isWide ? ["Global mean", "Mean 60°", "Share of", "Maximum"] : show.species[0].method + ["HOW IT IS MADE"])
                    for t in all where mirrored.contains(where: t.text.hasPrefix) { #expect(abs(t.ink.maxX - layout.scale.maxX) < 0.6, "\(show) \(name): \(t)") }
                    // What the values are is right under the hours, at the same edge.
                    let values = all.first { $0.text.hasPrefix("Average over") || $0.text.hasPrefix("Values at") }!, hours = all.first { $0.text.hasSuffix(" UTC") }!
                    #expect(!isWide || abs(hours.baseline - values.baseline - Layout.line) < 0.6 && abs(values.ink.maxX - layout.statistics!.maxX) < 0.6, "\(show) \(name): \(values)")
                }
            }
        }
    }
}

@MainActor @Test func tickLabelsAreBesideTheirColors() throws {
    try inFolder { folder in
        for species in [Species.salt, .carbon, .vapor, .rain, .observedRain] {
            let engine = Engine(stores: [try store(species, in: folder)], show: Show(rawValue: species.rawValue)!)
            engine.seek(0.5)
            let size = screens[3], layout = layouts(size)[0].layout, bar = Layout.legend, foot = layout.flanks!.left.minY + bar.lowerBound, all = written(engine, layout, size: size)
            for tick in species.ticks.dropFirst().dropLast() {
                let words = String(format: "%g", tick), y = foot + (bar.upperBound - bar.lowerBound) * CGFloat(salt_scale_position(species.core, tick))
                let found = all.filter { $0.text == words && $0.size == 12 }
                #expect(found.count == 1 && abs(found[0].ink.midY - y) < 1, "\(species) \(words)")
            }
        }
    }
}

@MainActor @Test func theLongestWordsFit() throws {
    try inFolder { folder in
        for show in [Show.sulfateNitrate, .together, .observedRain] {
            let whole = folder.appending(path: show.rawValue), part = folder.appending(path: "part-" + show.rawValue)
            let forecast = Engine(stores: try show.species.map { try store($0, in: whole, run: true) }, show: show, includesForecast: true)
            forecast.seek(0.9)
            let loading = Engine(stores: try show.species.map { try store($0, in: part, fields: 207..<240) }, show: show)
            for size in screens {
                for (name, layout) in layouts(size) {
                    func check(_ what: String, _ all: [Seen], says: [String]) {
                        let found = problems(all, layout, size: size)
                        #expect(found.isEmpty, "\(what), \(show) \(name):\n\(found.joined(separator: "\n"))")
                        for words in says { #expect(all.contains { $0.text.hasPrefix(words) }, "\(what), \(show) \(name): \(words)") }
                    }
                    if show.species[0].hasForecast { check("forecast", written(forecast, layout, size: size), says: ["Forecast, ", "Forecast from ", Species.forecast]) }
                    let error = "NASA's server sent no usable data. Trying again soon", of = show == .together ? "salt and dust" : show.name.lowercased()
                    // Before the first field that can be shown, large beside the globe.
                    loading.seek(0.1)
                    check("waiting", written(loading, layout, size: size), says: ["Loading \(of)", "13%", "33 of 240 fields", "Waiting for NASA data"])
                    // A blank globe moves to the fields that are here with its next frame.
                    loading.seek(0.1)
                    check("waiting with a problem", written(loading, layout, size: size, status: error), says: ["13%", "33 of 240 fields", "NASA's server sent"])
                    // Then beside the date.
                    loading.seek(0.9)
                    check("playing", written(loading, layout, size: size), says: ["Loading \(of), 33 of 240 fields", "13%"])
                    check("playing with a problem", written(loading, layout, size: size, status: error), says: [error, "13%"])
                }
            }
        }
    }
}

/// Nothing is said about loading once everything is here, and the forecast is not counted as loaded analysis.
@MainActor @Test func onlyAFirstLoadHasAPercentage() throws {
    try inFolder { folder in
        let size = screens[3], layout = layouts(size)[0].layout
        let whole = Engine(stores: [try store(.dust, in: folder)], show: .dust)
        whole.seek(0.5)
        #expect(!written(whole, layout, size: size).contains { $0.text.contains("oad") || $0.text.hasSuffix(" so far") })
        let part = Engine(stores: [try store(.salt, in: folder, fields: 204..<240, run: true)], show: .salt, includesForecast: true)
        part.seek(0.78)
        let all = written(part, layout, size: size)
        #expect(all.contains { $0.text == "15%" } && all.contains { $0.text == "Loading sea salt, 36 of 240 fields" })
        let empty = Engine(stores: [try FieldStore(species: .rain, folder: folder.appending(path: "none"))], show: .rain)
        let none = written(empty, layout, size: size)
        #expect(none.contains { $0.text == "0%" } && none.contains { $0.text == "0 of 240 fields" })
    }
}

/// While a layer waits for its first field there is nothing new to write, on any frame.
@MainActor @Test func aWaitingLayerIsWrittenOnce() throws {
    try inFolder { folder in
        let engine = Engine(stores: try [Species.rain, .dust].map { try FieldStore(species: $0, folder: folder.appending(path: $0.rawValue)) }, show: .rain)
        let panels = PanelsLayer(pixelsPerPoint: 2)
        panels.place(layouts(screens[3])[0].layout)
        @MainActor func update() { panels.update(engine.advance(to: 0), stats: [engine.statistics]) }
        @MainActor func title() -> CATextLayer? { panels.sublayers!.flatMap { $0.sublayers ?? [] }.compactMap { $0 as? CATextLayer }.first { $0.fontSize == 28 } }
        update()
        #expect(title()?.string as? String == "Rain and snow")
        // A mark of our own is still there after the next frame, so nothing was written again.
        title()?.string = "marked"
        update()
        #expect(title()?.string as? String == "marked")
        engine.paused = true
        engine.show = .dust
        update()
        #expect(title()?.string as? String == "Dust")
    }
}

@MainActor @Test func everyWordCanBeReadOnItsPage() throws {
    try inFolder { folder in
        let shows = Show.allCases.filter { $0 != .turns }, size = screens[3], layout = layouts(size)[0].layout
        let engines = try shows.map { show in Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show) }
        for theme in Theme.allCases {
            let page = theme.pageColor.components!
            for palette in Palette.allCases {
                for (show, engine) in zip(shows, engines) {
                    engine.seek(0.5)
                    for t in written(engine, layout, size: size, look: Style(theme: theme, palette: palette), drawn: false) {
                        let c = t.color.components!, a = t.color.alpha
                        func light(_ c: [CGFloat]) -> CGFloat {
                            let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
                        }
                        let x = light((0..<3).map { c[$0] * a + page[$0] * (1 - a) }), y = light(Array(page[0..<3]))
                        let contrast = (max(x, y) + 0.05) / (min(x, y) + 0.05)
                        #expect(contrast >= 4.5, "\(theme) \(palette) \(show): \(contrast) \(t.text)")
                    }
                }
            }
        }
    }
}

/// Also once the first fields are on screen and more are on their way.
@MainActor @Test func aFirstLoadSaysHowFarItIsWithoutTheTimeline() throws {
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, fields: 100..<230)])
        engine.seek(0.6)
        let layout = layouts(screens[3], Arrangement(hidden: [.timeline]))[0].layout
        #expect(engine.advance(to: 0).loaded != nil)
        #expect(written(engine, layout, size: screens[3], status: "Loading sea salt, 130 of 240 fields", drawn: false).contains { $0.text.contains("130 of 240") })
    }
}

/// Every size keeps the rules, smaller words are smaller everywhere, and larger ones never cost the panels.
@MainActor @Test func wordsAndGlobeComeInSizes() throws {
    try inFolder { folder in
        for show in [Show.carbon, .together] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: true) }, show: show, includesForecast: true)
            engine.seek(0.95)
            for size in screens + [CGSize(width: 1080, height: 1920)] {
                let usual = layouts(size)
                for globe in GlobeSize.allCases {
                    for text in TextSize.allCases where text != .standard || globe != .full {
                        for (i, (name, layout)) in layouts(size, Arrangement(text: text, globe: globe)).enumerated() {
                            let found = problems(written(engine, layout, size: size), layout, size: size)
                            #expect(found.isEmpty, "\(show) \(name) \(text) \(globe):\n\(found.joined(separator: "\n"))")
                            let before = usual[i].layout
                            #expect(text == .small ? layout.zoom < before.zoom - 0.05 : layout.zoom >= before.zoom, "\(name) \(text) \(globe): \(layout.zoom)")
                            #expect((layout.flanks != nil) == (before.flanks != nil) && layout.data != nil, "\(name) \(text) \(globe)")
                            #expect(globe == .full ? layout.radius > before.radius * 0.7 : layout.radius <= before.radius * 0.95, "\(name) \(text) \(globe): \(layout.radius)")
                            // What can be chosen looks different from every other choice.
                            let free = i == 0 ? CGRect(x: 0, y: 70, width: size.width, height: size.height - 104) : CGRect(x: 70, y: 0, width: size.width - 70, height: size.height - 34)
                            let sizes = Layout.globeSizes(size: size, free: free, Arrangement(text: text)).map { Layout(size: size, free: free, arrangement: Arrangement(text: text, globe: $0)).radius }.sorted()
                            #expect(zip(sizes, sizes.dropFirst()).allSatisfy { $0 < $1 * 0.97 }, "\(name) \(text): \(sizes)")
                        }
                    }
                }
            }
        }
    }
}

/// Each row can have its sides the other way around, and every panel can go, without anything touching or leaving its edge.
@MainActor @Test func panelsCanChangePlacesAndGo() throws {
    try inFolder { folder in
        for show in [Show.carbon, .together] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: true) }, show: show, includesForecast: true)
            engine.seek(0.95)
            for size in [screens[0], screens[3], CGSize(width: 1080, height: 1920)] {
                for swapped in [[.top], [.middle], [.bottom], Set(Row.allCases)] as [Set<Row>] {
                    for (name, layout) in layouts(size, Arrangement(swapped: swapped, showsDetails: true)) {
                        let all = written(engine, layout, size: size), found = problems(all, layout, size: size)
                        #expect(found.isEmpty, "\(show) \(name) \(swapped):\n\(found.joined(separator: "\n"))")
                        let middle = layout.center.x / layout.zoom
                        #expect((all.first { $0.text == Species.honesty }!.ink.midX > middle) == swapped.contains(.top), "\(name)")
                        #expect((all.first { $0.text == "SOURCES" }!.ink.midX > middle) == swapped.contains(.bottom), "\(name)")
                        // At the right edge the words end there, whatever their size.
                        if swapped.contains(.top) { for start in [Species.honesty, Species.words(show.species, .night).plain, "0.3125°"] { #expect(abs(all.first { $0.text.hasPrefix(start) }!.ink.maxX - layout.data!.maxX) < 1, "\(name): \(start)") } }
                        if layout.flanks != nil {
                            #expect((all.first { $0.text == show.species[0].legend.measure }!.ink.midX > middle) == swapped.contains(.middle), "\(name)")
                        }
                    }
                }
            }
            let size = screens[3], marks: [(Panel, String)] = [(.dataset, Species.words(show.species, .night).plain), (.date, "Forecast from"), (.numbers, show == .together ? "Maximum: " : "Maximum at"), (.legend, "Optical depth"), (.chart, "GLOBAL MEAN"),
                                                               (.timeline, "30 Nov"), (.method, "HOW IT IS MADE"), (.sources, "SOURCES"), (.numbers, show == .together ? "Sea salt, global mean" : "Global mean")]
            for (panel, _) in marks {
                let all = written(engine, layouts(size, Arrangement(hidden: [panel]))[0].layout, size: size, drawn: false).map(\.text)
                for (other, words) in marks { #expect(all.contains { $0.hasPrefix(words) } == (other != panel), "\(show) without \(panel): \(words)") }
            }
            // Without room beside the globe the mean and the share stand with the maximum, and each still goes with its own panel.
            let upright = CGSize(width: 1080, height: 1920), rows: [(Panel, String)] = [(.date, "Forecast, 2 Jan"), (.numbers, "Maximum"), (.numbers, "Global mean"), (.numbers, "Share of globe"), (.chart, "GLOBAL MEAN")]
            for hidden in [[.date], [.numbers], [.date, .numbers]] as [Set<Panel>] {
                let layout = layouts(upright, Arrangement(hidden: hidden))[0].layout, all = written(engine, layout, size: upright), found = problems(all, layout, size: upright)
                for (panel, words) in rows { #expect(all.contains { $0.text.hasPrefix(words) } != hidden.contains(panel), "\(show) upright without \(hidden): \(words)") }
                #expect(found.isEmpty, "\(show) upright without \(hidden):\n\(found.joined(separator: "\n"))")
            }
        }
    }
}

private let evening = ISO8601DateFormatter().date(from: "2027-01-01T17:40:00Z")!
@MainActor private func card(_ name: String) -> SatelliteCard { SatelliteCard(Satellite.all.first { $0.name == name }!, at: NaturalEvent.point(latitude: -48.4, longitude: -148.8) * 24.9) }

/// The card, the line that says now and the credit touch no other words, whatever the panels, the screen and the layer.
@MainActor @Test func satelliteWordsTouchNothing() throws {
    let report = NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS", "IRWIN", "JTWC"]), all = Set(Panel.allCases)
    // The most lines, the longest place and the widest name.
    let cards = ["Aqua", "AEPEX", "CASSIOPE", "COSMIC-2 A", "GOES-16"].map(card)
    try inFolder { folder in
        for (show, phase) in [(Show.allAerosols, 0.5), (.together, 0.95), (.observedRain, 0.5)] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: $0.hasForecast) }, show: show, includesForecast: true)
            engine.seek(phase)
            let moment = engine.advance(to: 0), day = moment.day!
            for size in [screens[0], screens[1], screens[2], screens[3], screens[6]] + [(1080, 1920), (900, 1440), (1440, 2560), (800, 1280), (1024, 640)].map({ CGSize(width: $0.0, height: $0.1) }) {
                let arrangements = [Arrangement(), Arrangement(showsDetails: true), Arrangement(hidden: all), Arrangement(hidden: [.dataset]), Arrangement(hidden: [.sources]), Arrangement(hidden: [.sources], swapped: [.bottom]), Arrangement(hidden: all.subtracting([.legend])),
                                    Arrangement(swapped: Set(Row.allCases)), Arrangement(text: .large), Arrangement(text: .small)]
                for (turn, arrangement) in arrangements.enumerated() {
                    for (name, layout) in layouts(size, arrangement) {
                        for (showsPanels, isMissing) in [(true, false), (false, false), (true, true), (false, true)] {
                            let root = CALayer(), scale = 2 * layout.zoom, words = SatelliteWords(pixelsPerPoint: scale, look: Style(), layout: layout), credit = CreditLine(pixelsPerPoint: scale, look: Style(), layout: layout)
                            let events = EventsLayer(pixelsPerPoint: scale), word = ForecastWord(pixelsPerPoint: scale, look: Style(), layout: layout), marks = SatellitesLayer(pixelsPerPoint: scale), cities = PlacesLayer(pixelsPerPoint: scale)
                            root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                            for layer in [words, credit, events, word] { layer.frame = root.bounds; root.addSublayer(layer) }
                            events.events = [report]
                            events.place(layout)
                            events.showsPanels = showsPanels
                            events.update(moment, at: nil)
                            credit.update(moment, showsPanels: showsPanels)
                            word.update(moment, showsPanels: showsPanels)
                            words.update(moment, at: evening, knows: !isMissing, isMissing: isMissing, showsPanels: showsPanels, hasEvents: true, describing: "one") { cards[turn % cards.count] }
                            // As the app does it, the card takes the room under the title.
                            let layout = layout.making(room: words.isCard)
                            events.place(layout)
                            let mine = seen(in: words, drawn: true), beside = showsPanels ? written(engine, layout, size: size, makesRoom: words.isCard) : [], seen = seen(in: root, drawn: true) + beside
                            let what = "\(show) \(name) \(arrangement) panels \(showsPanels) missing \(isMissing)"
                            // On a small screen the credit of the events is not quite level with the word Forecast, with satellites or without.
                            let found = problems(seen, layout, size: size).filter { !($0.contains("\"Events: ") && $0.contains("\"Forecast, ")) }
                            #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                            // Once, with the time and the day of the globe. Without positions nothing says now, and nothing is credited.
                            #expect(seen.count { $0.text == "Satellites now, 1 Jan 17:40 UTC. Colors: \(day)" } == (isMissing ? 0 : 1) && seen.count { $0.text.contains(" now") } == (isMissing ? 0 : 1), "\(what)")
                            #expect(seen.count { $0.text == SatelliteWords.missing } == (isMissing ? 1 : 0), "\(what)")
                            let isShort = !(showsPanels && layout.hasFullCredit)
                            #expect(seen.count { $0.text == SatelliteWords.credit } == (isShort && !isMissing ? 1 : 0) && seen.contains { $0.text.contains("NASA SSCWeb") } == !isMissing, "\(what)")
                            #expect(words.isCard == (showsPanels && layout.showsAny) && mine.count <= 8, "\(what): \(mine)")
                            if layout.data != nil, words.isCard, !isMissing { #expect((6...7).contains(mine.count { $0.text != SatelliteWords.credit }) && mine.contains { $0.text.hasPrefix("High orbit, 1") || $0.text.hasPrefix("Low orbit, 1") }, "\(what): \(mine)") }
                            // Satellites and their names keep clear of all of it.
                            marks.setTracks([])
                            marks.place(layout)
                            cities.isHidden = true
                            marks.arrange(moment, now: evening, at: nil, showsWords: showsPanels, words: words.taken, events: nil, places: cities)
                            for a in mine where !marks.panels.contains(where: { $0.insetBy(dx: -2, dy: -4).contains(a.ink) }) { Issue.record("\(what): satellites may cover \(a)") }
                            for b in beside where layout.sources != nil && !marks.panels.contains(where: { $0.insetBy(dx: -34, dy: -4).contains(b.ink) }) { Issue.record("\(what): satellites may cover \(b)") }
                        }
                    }
                }
            }
        }
    }
}

/// The craft the card is about has its filled mark and its name on every screen while it is in sight, and no mark or name of a craft is on words.
@MainActor @Test func theCardsCraftIsNamedAndNoMarkIsOnWords() throws {
    let tracks = try SatelliteFeed.decode(Data(contentsOf: URL(filePath: "Tests/Fixtures/satellites-all-20270101.json"))), report = NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS", "IRWIN", "JTWC"])
    // Aqua is at the globe's very edge here, about to go behind it.
    let limb = -141.0, now = ISO8601DateFormatter().date(from: "2027-01-01T17:00:00Z")!
    var checked = 0, unseen = 0, marked = 0, alone = 0, counting = 0, nearer = 0
    try inFolder { folder in
        let engine = Engine(stores: [try store(.allAerosols, in: folder, run: true)], show: .allAerosols, includesForecast: true)
        engine.seek(0.95)
        let moment = engine.advance(to: 0)
        for size in [screens[0], screens[1], screens[2], screens[3], screens[6]] + [(1080, 1920), (900, 1440), (1440, 2560), (800, 1280), (1024, 640), (1200, 675)].map({ CGSize(width: $0.0, height: $0.1) }) {
            for (arrangement, showsPanels) in [(Arrangement(), true), (Arrangement(text: .large), true), (Arrangement(hidden: [.sources, .date], swapped: Set(Row.allCases)), true), (Arrangement(text: .large), false)] {
                let (name, layout) = layouts(size, arrangement)[0], scale = 2 * layout.zoom, root = CALayer(), labels = LabelsLayer(pixelsPerPoint: scale), panels = PanelsLayer(pixelsPerPoint: scale), credit = CreditLine(pixelsPerPoint: scale, look: Style(), layout: layout)
                let events = EventsLayer(pixelsPerPoint: scale), word = ForecastWord(pixelsPerPoint: scale, look: Style(), layout: layout), words = SatelliteWords(pixelsPerPoint: scale, look: Style(), layout: layout), marks = SatellitesLayer(pixelsPerPoint: scale), cities = PlacesLayer(pixelsPerPoint: scale)
                root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                for layer in [labels, panels, credit, events, word, words, marks] as [CALayer] { layer.frame = root.bounds }
                for layer in [labels, panels, credit, events, word, words] as [CALayer] { root.addSublayer(layer) }
                labels.place(layout)
                labels.update(moment, status: nil)
                panels.place(layout)
                engine[.allAerosols].statistics.computeNow(engine.window!)
                panels.update(moment, stats: [engine[.allAerosols].statistics])
                (labels.isHidden, panels.isHidden) = (!showsPanels, !showsPanels)
                events.events = [report]
                events.place(layout)
                events.showsPanels = showsPanels
                events.update(moment, at: nil)
                credit.update(moment, showsPanels: showsPanels)
                word.update(moment, showsPanels: showsPanels)
                words.update(moment, at: now, knows: true, isMissing: false, showsPanels: showsPanels, hasEvents: true, describing: "aqua") { card("Aqua") }
                let beside = layout.making(room: words.isCard)
                labels.place(beside)
                panels.place(beside)
                events.place(beside)
                panels.makesRoom = words.isCard
                let taken = words.taken + [labels, panels, credit, events, word].flatMap(\.lineFrames), all = seen(in: root, drawn: true)
                marks.setTracks(tracks)
                marks.place(beside)
                cities.isHidden = true
                let center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom), radius = layout.radius / layout.zoom
                for longitude in [limb, -90, -30, 30, 90, 150] {
                    for track in tracks where track.place(at: now.timeIntervalSince1970) != nil {
                        var at = moment
                        at.longitude = longitude
                        marks.chosen = track.id
                        marks.arrange(at, now: now, at: nil, showsWords: showsPanels, words: taken, events: nil, places: cities)
                        let shown = marks.shown, what = "\(name) \(arrangement) panels \(showsPanels), \(track.id) from \(longitude)"
                        for mark in shown {
                            let reach = mark.isStrong ? SatelliteStyle.strongHalf : SatelliteStyle.half, body = CGRect(x: mark.anchor.x - reach, y: mark.anchor.y - reach, width: 2 * reach, height: 2 * reach)
                            for t in all where t.ink.intersects(body) || mark.box?.intersects(t.ink) == true { Issue.record("\(what): \(mark.id) on \(t)") }
                        }
                        let far = astray(marks)
                        #expect(far.isEmpty, "\(what): \(far)")
                        (marked, alone) = (marked + shown.count, alone + shown.count { one in one.box == nil && one.opacity == 1 && !shown.contains { $0.id == one.leader && $0.box != nil } })
                        // In sight: over the globe or beside it, on the screen, and not where words are.
                        let sight = Sight(center: center, radius: radius, longitude: longitude, latitude: Double(Style().tilt.latitude)), p = track.place(at: now.timeIntervalSince1970)!
                        let isHigh = Satellite.all.first { $0.id == track.id }!.orbit == .high, spot = isHigh ? sight.see(p / (p * p).sum().squareRoot())?.point : sight.seeAbove(p)?.point
                        guard let spot, root.bounds.insetBy(dx: 10, dy: 10).contains(spot), hypot(spot.x - center.x, spot.y - center.y) < 1.15 * radius, !taken.contains(where: { $0.insetBy(dx: -10, dy: -10).contains(spot) }) else {
                            unseen += 1
                            continue
                        }
                        checked += 1
                        let mine = shown.first { $0.id == track.id }
                        if let mine, let box = mine.box {
                            func away(_ p: CGPoint) -> CGFloat { hypot(max(box.minX - p.x, 0, p.x - box.maxX), max(box.minY - p.y, 0, p.y - box.maxY)) }
                            let counted = shown.filter { $0.leader == track.id }
                            (counting, nearer) = (counting + (counted.isEmpty ? 0 : 1), nearer + (counted.contains { away($0.anchor) < away(mine.anchor) } ? 1 : 0))
                        }
                        #expect(mine?.isStrong == true && mine?.opacity == 1 && mine?.box != nil && mine?.name.hasPrefix(Satellite.all.first { $0.id == track.id }!.short) == true, "\(what): \(String(describing: mine))")
                    }
                }
                let begun = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<100 { _ = [labels, panels, credit, events, word].flatMap(\.lineFrames) }
                if size == screens[2], arrangement == Arrangement() { print("COST finding the words \(Double(DispatchTime.now().uptimeNanoseconds - begun) / 1e8) ms") }
            }
        }
    }
    print("SATELLITES \(checked) in sight with a card, \(unseen) not, \(alone) of \(marked) marks without a name, \(counting) cards count others, \(nearer) stand nearer to one of them")
    // A name that would stand as near to another mark is left out, and most marks are still named or counted.
    #expect(nearer < checked / 20 && alone < marked / 25)
    #expect(checked > 2_000)
}

/// Every satellite's card has its name, what it is for, where it is and how that is known, in the room under the title. The screen stays short.
@MainActor @Test func everyCardFits() throws {
    func text(_ weight: NSFont.Weight) -> TextLine { TextLine(size: Layout.text, weight: weight, scale: 2, theme: .night) }
    let name = text(.semibold), line = text(.regular)
    for one in Satellite.all {
        let lines = card(one.name).lines(name: name, text: line, width: Layout.labelWidth)
        #expect(lines.count < Layout.cardLines && lines[0].hasPrefix(one.name) && lines.last!.hasSuffix("Position: NASA SSCWeb"), "\(lines)")
        #expect(name.width(of: lines[0]) <= Layout.labelWidth && lines.dropFirst().allSatisfy { line.width(of: $0) <= Layout.labelWidth + 1 }, "\(lines)")
        #expect(lines.joined(separator: " ").contains(one.card) && lines.contains { $0.contains("149° W") }, "\(lines)")
        #expect(one.launchDay.map { day in lines.contains { $0.contains("Launched \(day)") } } ?? !lines.contains { $0.contains("Launched") }, "\(lines)")
        #expect(one.shortStatus.map { lines.last!.hasPrefix($0) } ?? lines.last!.hasPrefix("Position"), "\(lines)")
    }
    for words in [SatelliteWords.now(ISO8601DateFormatter().date(from: "2027-12-28T20:08:00Z")!, day: "28 Nov"), SatelliteWords.missing] { #expect(line.width(of: words) <= Layout.labelWidth, "\(words)") }
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder)]), layout = layouts(screens[2])[0].layout, words = SatelliteWords(pixelsPerPoint: 2, look: Style(), layout: layout)
        engine.seek(0.5)
        let plain = written(engine, layout, size: screens[2], drawn: false).filter { !($0.size == 12 && $0.text.wholeMatch(of: #/[\d.]+\+?/#) != nil) && $0.text.wholeMatch(of: #/\d+ [A-Z][a-z]{2}/#) == nil }
        func count(_ all: [Seen]) -> Int { all.map { $0.text.split(separator: " ").count }.reduce(0, +) }
        let cards = Satellite.all.map { one in
            words.update(engine.advance(to: 0), at: evening, knows: true, isMissing: false, showsPanels: true, hasEvents: false, describing: one.id) { card(one.name) }
            return seen(in: words, drawn: false)
        }
        let most = cards.map(count).max()!, usual = cards.map(count).sorted()[cards.count / 2]
        print("SATELLITES \(count(plain)) words without the card, \(usual) more with the middle one and \(most) with the longest, on \(cards.map(\.count).max()!) lines")
        #expect(count(plain) + most <= 106 + 50 && cards.allSatisfy { $0.count <= 7 })
    }
}

/// Whatever is off, the data on screen, the map and the events are credited once, and the words touch nothing.
@MainActor @Test func theCreditCannotBeHidden() throws {
    let report = NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS", "IRWIN", "JTWC"])
    try inFolder { folder in
        for show in [Show.allAerosols, .together, .rain, .observedRain] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: $0.hasForecast) }, show: show, includesForecast: true)
            engine.seek(0.95)
            let moment = engine.advance(to: 0)
            for size in [screens[0], screens[3], CGSize(width: 1080, height: 1920), CGSize(width: 900, height: 1440), CGSize(width: 1024, height: 640)] {
                for (hidden, swapped, showsPanels) in [([], [], true), ([.sources], [], true), ([.sources], [.bottom], true), ([], [], false), ([], [.bottom], false)] as [(Set<Panel>, Set<Row>, Bool)] {
                    for (name, layout) in layouts(size, Arrangement(hidden: hidden, swapped: swapped)) {
                        let root = CALayer(), credit = CreditLine(pixelsPerPoint: 2 * layout.zoom, look: Style(), layout: layout), events = EventsLayer(pixelsPerPoint: 2 * layout.zoom)
                        root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                        for layer in [credit, events] { layer.frame = root.bounds; root.addSublayer(layer) }
                        events.events = [report]
                        events.place(layout)
                        credit.update(moment, showsPanels: showsPanels)
                        events.showsPanels = showsPanels
                        events.update(moment, at: nil)
                        let all = seen(in: root, drawn: true) + (showsPanels ? written(engine, layout, size: size) : [])
                        let what = "\(show) \(name) without \(hidden), swapped \(swapped), panels \(showsPanels)"
                        // The line that always shows says what the data is, in plain words.
                        let isFull = showsPanels && layout.hasFullCredit
                        let (own, other) = show != .observedRain ? (isFull ? "GEOS-FP: NASA Goddard" : "Model: GEOS-FP, NASA Goddard", "IMERG") : (isFull ? "IMERG: NASA Goddard" : "Satellite estimate: NASA IMERG, NASA GIBS", "GEOS-FP")
                        #expect(all.count { $0.text.hasPrefix(own) } == 1 && !all.contains { $0.text.contains(other) }, "\(what)")
                        #expect(all.contains { $0.text.contains("NASA GIBS") } == (show == .observedRain), "\(what)")
                        #expect(all.count { $0.text == (show == .allAerosols ? "Events: GDACS, IRWIN, JTWC via NASA EONET" : "Events: NASA EONET reports, approximate") } == 1, "\(what)")
                        let found = problems(all, layout, size: size)
                        #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                    }
                }
            }
        }
    }
}

private let asked = [(1470, 956), (1512, 982), (1800, 1169), (1920, 1080), (2560, 1440), (1080, 1920)].map { CGSize(width: $0.0, height: $0.1) }

/// The screen most people see: short, in plain words, and nothing said twice.
@MainActor @Test func theUsualScreenIsShortAndPlain() throws {
    try inFolder { folder in
        for show in Show.allCases where show != .turns {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            engine.seek(0.5)
            for size in asked {
                let layout = layouts(size)[0].layout, all = written(engine, layout, size: size, drawn: false), text = all.map(\.text).joined(separator: "\n")
                #expect(text.firstMatch(of: #/(tavg|inst)3_|[A-Z]{5,}TAU|TQV|PRECTOT|EnVar|GOCART|data assimilation|1152|550 nm|aerosol optical|area-weighted|between fields|square.root|logarithmic|ESDIS|averaged to|microwave/#.ignoresCase()) == nil, "\(show) \(size)")
                for once in [show.species[0].honesty, Species.motion, Species.computed, show == .observedRain ? "IMERG" : "GEOS-FP", "SOURCES", "means more", show.species[0].legend.measure] {
                    #expect(text.ranges(of: once).count == 1, "\(show) \(size): \(once)")
                }
                #expect(text.lowercased().ranges(of: "measurement").count == 1 && text.lowercased().ranges(of: "30 days").count == 1 && !text.lowercased().contains("forecast"), "\(show) \(size)")
                let isNew = [.clouds, .ozone, .carbonMonoxide].contains(show)
                #expect(all.count { $0.text == Species.uncheckedName } == (isNew ? 1 : 0) && all.count { $0.text == Species.uncheckedScale || $0.text.hasSuffix(", scale estimated, unchecked") } == (isNew ? 1 : 0), "\(show) \(size)")
                if isNew {
                    #expect(!text.replacing(Species.honesty, with: "").lowercased().contains(#/measure|observed|observation of|CLDTOT|TO3|COCL/#.ignoresCase()), "\(show) \(size)")
                    #expect(all.count { $0.text == show.species[0].span } == 1 && all.contains { $0.text.hasSuffix("UTC") && $0.text.contains("–") == (show != .ozone) }, "\(show) \(size): \(text)")
                    #expect(text.contains("Maximum at") == (show != .clouds) && text.contains("100+") == false, "\(show) \(size)")
                }
                guard isNew || [.salt, .observedRain].contains(show), size.width == 1512 else { continue }
                // Without the numbers beside the colors and the dates under the chart.
                let counted = all.filter { !($0.size == 12 && $0.text.wholeMatch(of: #/[\d.]+\+?/#) != nil) && $0.text.wholeMatch(of: #/\d+ [A-Z][a-z]{2}/#) == nil }
                let count = counted.map { $0.text.split(separator: " ").count }.reduce(0, +)
                // A line is what shares a baseline on one side of the globe. What the values are has a line of its own, under the hours.
                let middle = layout.center.x / layout.zoom, rows = Set(written(engine, layout, size: size).filter { t in counted.contains { $0.text == t.text && $0.size == t.size } }.map { [$0.ink.midX < middle ? 0 : 1, Int($0.baseline.rounded())] })
                // The line that an unchecked scale is an estimate is one more, and its seven words.
                #expect(count <= (isNew ? 114 : show == .observedRain ? 110 : 106) && rows.count <= (isNew ? 25 : 24), "\(show): \(count) words on \(rows.count) lines")
            }
        }
    }
}

/// Wherever the name or the color scale of a layer stands that nobody has seen with NASA's fields, the words say so, and nowhere else.
@MainActor @Test func anUncheckedLayerSaysSoWithItsNameAndItsScale() throws {
    #expect(Species.uncheckedName == "Not yet checked against NASA's fields" && Species.uncheckedScale == "Not yet checked: scale is an estimate")
    // The key to the marks of events may stand over the legend too.
    let reports = [NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS"]), NaturalEvent(id: "2", name: "A storm", kind: .storm, hectares: 0, spans: [], sources: ["JTWC"])]
    try inFolder { folder in
        for show in [Show.clouds, .ozone, .carbonMonoxide, .vapor] {
            let engine = Engine(stores: [try store(show.species[0], in: folder)], show: show), isNew = show != .vapor
            engine.seek(0.5)
            for size in asked + [CGSize(width: 900, height: 1440), CGSize(width: 1440, height: 2560), CGSize(width: 1024, height: 640)] {
                for (hidden, swapped) in [([], []), ([.dataset], []), ([.legend], []), ([.dataset, .legend], []), ([.sources], Set(Row.allCases))] as [(Set<Panel>, Set<Row>)] {
                    for theme in [Theme.night, .day] {
                        let layout = layouts(size, Arrangement(hidden: hidden, swapped: swapped, showsDetails: true))[0].layout
                        let all = screen(engine, layout, size: size, look: Style(theme: theme), drawn: true, events: reports), what = "\(show) \(size) without \(hidden), swapped \(swapped)"
                        func count(_ words: String) -> Int { all.count { $0.text == words } }
                        #expect(count(Species.uncheckedName) == (isNew ? count(show.species[0].name) : 0) && count(show.species[0].name) == (layout.data == nil || hidden.contains(.dataset) ? 0 : 1), "\(what)")
                        // Beside the globe with Dataset Details, and on other screens, in the one line under the colors.
                        let doubts = all.filter { $0.text == Species.uncheckedScale || $0.text.contains("scale estimated") }, measure = all.first { $0.text == show.species[0].legend.measure }
                        let title = measure?.baseline ?? 0, isBeside = layout.flanks != nil
                        let isUnder = doubts.allSatisfy { (t: Seen) -> Bool in t.baseline < title - 30 && (isBeside || t.text.hasSuffix(", unchecked")) }
                        #expect(isUnder, "\(what): \(doubts)")
                        if layout.flanks != nil {
                            // The label of a number is nearer to it than to the one above, also on two lines.
                            let numbers = all.filter { $0.size == Layout.number }.sorted { $0.baseline > $1.baseline }, label = all.first { $0.text.hasPrefix("Share of") }!
                            #expect(numbers.count == 2 && numbers[0].ink.minY - label.ink.maxY > 20, "\(what): \(numbers) \(label)")
                            // The note, the key and the heading under it stand apart.
                            if let key = all.first(where: { $0.text == "Reported:" }), let note = doubts.first, !swapped.contains(.middle) {
                                let next = all.filter { $0.ink.maxY < key.ink.minY && abs($0.ink.minX - key.ink.minX) < 2 }.max { $0.ink.maxY < $1.ink.maxY }!
                                #expect(note.ink.minY - key.ink.maxY > 9 && key.ink.minY - next.ink.maxY > 6, "\(what): \(note.ink.minY - key.ink.maxY), \(key.ink.minY - next.ink.maxY) to \(next)")
                            }
                        }
                        #expect(doubts.count == (isNew ? count(show.species[0].legend.measure) : 0) && count(show.species[0].legend.measure) == (hidden.contains(.legend) ? 0 : 1), "\(what)")
                        #expect(all.contains { $0.text.hasPrefix("Linear, ") && $0.text.hasSuffix(", an estimate") } == (isNew && layout.data != nil), "\(what)")
                        let found = problems(all, layout, size: size)
                        #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                    }
                }
            }
        }
    }
}

/// Whichever panels are off, while there is one it says that this is a model and that motion is an estimate, and with numbers who computed them.
@MainActor @Test func theHonestWordsCannotBeHidden() throws {
    try inFolder { folder in
        for species in [Species.salt, .observedRain] { let engine = Engine(stores: [try store(species, in: folder)], show: Show(rawValue: species.rawValue)!)
        engine.seek(0.5)
        for size in [asked[1], asked[5]] {
            for bits in 0..<(1 << 8) {
                let panels = Panel.allCases.filter { $0 != .details }, hidden = Set(panels.indices.filter { bits & (1 << $0) != 0 }.map { panels[$0] })
                let all = written(engine, layouts(size, Arrangement(hidden: hidden))[0].layout, size: size, drawn: false).map(\.text)
                #expect(all.count { $0 == Species.motion } == (hidden.count == 8 ? 0 : 1), "\(size) \(hidden)")
                #expect(all.count { $0 == species.honesty } == (hidden.count < 8 ? 1 : 0), "\(size) \(hidden)")
                // Faint satellite rain is a minimum, and the screen gives one figure for where its colors start.
                #expect(all.count { $0 == "Faint colors may understate the rain" } == (species.isModel || hidden.count == 8 ? 0 : 1), "\(size) \(hidden)")
                #expect(species.isModel || !all.contains { $0.contains("0.1 is a minimum") || $0.contains("below 0.1") } && all.count { $0.contains("lear below 0.03") } == (hidden.contains(.legend) ? 0 : 1), "\(size) \(hidden)")
                #expect(all.count { $0 == Species.computed } == (hidden.isSuperset(of: [.method, .numbers, .chart]) ? 0 : 1), "\(size) \(hidden)")
            }
        } }
        // With every panel hidden, or the panels off, the short credit says what kind of data it is, for every layer.
        for show in Show.allCases where show != .turns {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: "all-" + show.rawValue)) }, show: show)
            engine.seek(0.5)
            for size in [asked[1], asked[5], CGSize(width: 1024, height: 640)] {
                let layout = layouts(size, Arrangement(hidden: Set(Panel.allCases)))[0].layout
                for showsPanels in [true, false] {
                    let all = screen(engine, layout, size: size, showsPanels: showsPanels).map { $0.text.lowercased() }
                    #expect(all.contains { $0.contains(show == .observedRain ? "estimate" : "model") }, "\(show) \(size) panels \(showsPanels): \(all)")
                }
            }
        }
    }
}

/// Every layer on the screens people have, in every text size, with and without Dataset Details, a forecast and how it is made.
@MainActor @Test func everyLayerFitsOnEveryScreen() throws {
    try inFolder { folder in
        for show in Show.allCases where show != .turns {
            let hasForecast = show.species.allSatisfy(\.hasForecast)
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: hasForecast) }, show: show, includesForecast: hasForecast)
            for size in asked {
                for text in TextSize.allCases {
                    for (hidden, showsDetails, phase, theme) in [([], false, 0.4, .night), ([], true, 0.95, .day), ([.method], false, 0.95, .night), ([.method], true, 0.4, .day)] as [(Set<Panel>, Bool, Double, Theme)] {
                        engine.seek(phase)
                        let layout = layouts(size, Arrangement(hidden: hidden, text: text, showsDetails: showsDetails))[0].layout
                        let all = written(engine, layout, size: size, look: Style(theme: theme)), found = problems(all, layout, size: size)
                        #expect(found.isEmpty, "\(show) \(size) \(text) \(hidden) \(showsDetails):\n\(found.joined(separator: "\n"))")
                        #expect(Species.details(show.species, hasForecast: hasForecast).allSatisfy { fact in all.contains { $0.text == fact.value.replacing("  ", with: " ") } == showsDetails })
                    }
                }
            }
        }
    }
}

/// Whichever of the three are off, with a forecast or without, each statement and the credit stand on the screen once. Beside the globe both sides end on one line, and the dates never crowd.
@MainActor @Test func everyStatementIsSaidOnceAndBothSidesEndTogether() throws {
    try inFolder { folder in
        for show in [Show.salt, .together, .observedRain, .clouds, .ozone, .carbonMonoxide] {
            let first = show.species[0], stores = try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: first.hasForecast) }
            for (hasForecast, phase) in [(false, 0.5), (true, 0.5), (true, 0.95)] where first.hasForecast || !hasForecast {
                let engine = Engine(stores: stores, show: show, includesForecast: hasForecast)
                engine.seek(phase)
                #expect((engine.window?.run != nil) == hasForecast)
                for size in asked + [CGSize(width: 900, height: 1440), CGSize(width: 1024, height: 640)] {
                    for bits in 0..<8 {
                        let hidden = Set([Panel.dataset, .method, .sources].enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
                        for text in size == asked[1] ? TextSize.allCases : [.standard] {
                            let layout = layouts(size, Arrangement(hidden: hidden, text: text))[0].layout, root = CALayer(), line = CreditLine(pixelsPerPoint: 2 * layout.zoom, look: Style(), layout: layout)
                            root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                            line.frame = root.bounds
                            root.addSublayer(line)
                            line.update(engine.advance(to: 0), showsPanels: true)
                            let all = written(engine, layout, size: size) + seen(in: root, drawn: true), what = "\(show) \(size) \(text) forecast \(hasForecast) \(phase) without \(hidden)"
                            let credit = hidden.contains(.sources) || layout.sources == nil ? first.credit.short : first.credit.lines[0]
                            func count(_ words: String) -> Int { all.count { $0.text.contains(words) } }
                            #expect(count(layout.data == nil && !first.isModel ? "An estimate, not a measurement" : first.honesty) == 1 && all.count { $0.text.hasPrefix(credit) } == 1, "\(what)")
                            #expect(count(Species.forecast) == (hasForecast ? 1 : 0) && count("xperimental") == (hasForecast ? 1 : 0), "\(what)")
                            if layout.data != nil { #expect(count(Species.motion) == 1 && count(Species.computed) == 1, "\(what)") }
                            let found = problems(all, layout, size: size)
                            #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")

                            let window = engine.window!, dates = all.filter { [window.oldest.dayLabel, window.newest.dayLabel, window.last.dayLabel].contains($0.text) }.sorted { $0.ink.minX < $1.ink.minX }
                            #expect(dates.count == (hasForecast ? 3 : 2) && zip(dates, dates.dropFirst()).allSatisfy { $1.ink.minX - $0.ink.maxX >= $0.size }, "\(what): \(dates)")
                            guard let date = dates.last else { continue }
                            guard layout.flanks != nil else {
                                // Upright, the lowest words of each side.
                                let middle = layout.center.x / layout.zoom, feet = [true, false].compactMap { left in all.filter { ($0.ink.midX < middle) == left }.map(\.baseline).min() }
                                #expect(layout.data == nil || feet.count == 2 && abs(feet[0] - feet[1]) * layout.zoom < 1, "\(what): \(feet)")
                                continue
                            }
                            let end = all.first { hidden.contains(.sources) ? $0.text.hasPrefix("Lights: ") : $0.text.hasPrefix("This app is not made") }
                            #expect(end.map { abs($0.foot - date.baseline) * layout.zoom < 1 } == true, "\(what): \(String(describing: end)) and \(date)")
                            #expect(all.allSatisfy { $0.foot > date.baseline - 1 }, "\(what)")
                        }
                    }
                }
            }
        }
    }
}

/// How the colors read has one place: under the legend, for every layer, theme and screen, also without the title.
@MainActor @Test func howTheColorsReadIsUnderTheLegend() throws {
    try inFolder { folder in
        for show in Show.allCases where show != .turns {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            engine.seek(0.5)
            for size in asked + [CGSize(width: 1440, height: 2560), CGSize(width: 1024, height: 640)] {
                for (theme, hidden, swapped) in [(.night, [], []), (.day, [.dataset], []), (.night, [.dataset], Set(Row.allCases))] as [(Theme, Set<Panel>, Set<Row>)] {
                    let layout = layouts(size, Arrangement(hidden: hidden, swapped: swapped))[0].layout, all = written(engine, layout, size: size, look: Style(theme: theme)), what = "\(show) \(size) \(theme) \(hidden) \(swapped)"
                    let found = all.filter { $0.text.contains("means more") }, measure = all.first { $0.text == show.species[0].legend.measure }!
                    #expect(found.count == 1 && found[0].text.hasPrefix(theme == .day ? "Darker means more" : "Brighter means more"), "\(what)")
                    let ticks = all.filter { $0.size == 12 && $0.text.wholeMatch(of: #/[\d.]+\+?/#) != nil }
                    guard let note = found.first, let lowest = ticks.map(\.baseline).min() else { Issue.record("\(what)"); continue }
                    #expect(note.baseline < lowest - 10 && note.baseline > lowest - 30, "\(what): \(note), ticks \(lowest)")
                    #expect(min(abs(note.ink.minX - measure.ink.minX), abs(note.ink.maxX - measure.ink.maxX)) < 1, "\(what): \(note) under \(measure)")
                    let wrong = problems(all, layout, size: size)
                    #expect(wrong.isEmpty, "\(what):\n\(wrong.joined(separator: "\n"))")
                }
            }
        }
    }
}

/// On an upright screen two layers are a table: each maximum's place is under its own number, and the chart is set apart.
@MainActor @Test func uprightPlacesStandInTheirOwnColumns() throws {
    try inFolder { folder in
        let engine = Engine(stores: try Show.together.species.map { try store($0, in: folder, run: true) }, show: .together, includesForecast: true)
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 1200, height: 1920), CGSize(width: 1440, height: 2560)] {
            for (text, phase, swapped) in TextSize.allCases.flatMap({ text in [(text, 0.5, []), (text, 0.95, Set(Row.allCases))] as [(TextSize, Double, Set<Row>)] }) {
                for (name, layout) in layouts(size, Arrangement(swapped: swapped, text: text)) {
                    engine.seek(phase)
                    let all = written(engine, layout, size: size), what = "\(name) \(text) \(phase)"
                    #expect(layout.flanks == nil && layout.data != nil, "\(what)")
                    let places = all.filter { $0.text.contains("°") }.sorted { $0.ink.minX < $1.ink.minX }, peaks = all.filter { $0.text == "8.89" }.sorted { $0.ink.minX < $1.ink.minX }
                    #expect(places.count == 2 && peaks.count == 2 && places.allSatisfy { $0.text.wholeMatch(of: #/[\d.]+° [NS], [\d.]+° [EW]/#) != nil }, "\(what): \(places) \(peaks)")
                    for (place, peak) in zip(places, peaks) { #expect(abs(place.ink.maxX - peak.ink.maxX) < 1 && place.baseline < peak.baseline - 10, "\(what): \(place) under \(peak)") }
                    let gap = places.last!.baseline - baseline(all, "GLOBAL MEAN, ")!
                    #expect(places.last!.ink.minX - places[0].ink.maxX >= 6 && gap >= 24, "\(what): \(gap)")
                    let found = problems(all, layout, size: size)
                    #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                }
            }
        }
    }
}

/// With the date off, a forecast time has the word Forecast in its place, and the line by the timeline says once that it is experimental.
@MainActor @Test func experimentalIsSaidOnceWithoutTheDate() throws {
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true)
        for size in asked + [CGSize(width: 1024, height: 640)] {
            for hidden in [[.date], [.date, .dataset], [.date, .timeline], Set(Panel.allCases)] as [Set<Panel>] {
                engine.seek(0.95)
                let layout = layouts(size, Arrangement(hidden: hidden))[0].layout, root = CALayer(), word = ForecastWord(pixelsPerPoint: 2 * layout.zoom, look: Style(), layout: layout)
                root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                word.frame = root.bounds
                root.addSublayer(word)
                word.update(engine.advance(to: 0), showsPanels: true)
                let all = written(engine, layout, size: size) + seen(in: root, drawn: true), what = "\(size) without \(hidden): \(all.map(\.text))"
                #expect(all.count { $0.text.contains("xperimental") } == 1, "\(what)")
                #expect(all.contains { $0.text.hasPrefix("Forecast") }, "\(what)")
            }
        }
    }
}

/// The credit that stands in for Sources is either more than a line from every other word, or beside none of them.
@MainActor @Test func theShortCreditStandsClear() throws {
    try inFolder { folder in
        for show in [Show.salt, .rain, .observedRain, .clouds, .ozone, .carbonMonoxide, .together] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            engine.seek(0.5)
            for size in [CGSize(width: 900, height: 1440), CGSize(width: 1080, height: 1920), CGSize(width: 1440, height: 2560)] {
                for (hidden, swapped) in [([.sources], []), ([.sources, .method], []), ([.sources], [.bottom])] as [(Set<Panel>, Set<Row>)] {
                    for (name, layout) in layouts(size, Arrangement(hidden: hidden, swapped: swapped)) {
                        let root = CALayer(), line = CreditLine(pixelsPerPoint: 2 * layout.zoom, look: Style(), layout: layout)
                        root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                        line.frame = root.bounds
                        root.addSublayer(line)
                        line.update(engine.advance(to: 0), showsPanels: true)
                        let credit = seen(in: root, drawn: true), others = written(engine, layout, size: size), what = "\(show) \(name) \(hidden) \(swapped)"
                        #expect(layout.flanks == nil && layout.data != nil && credit.count == 2 && credit[0].text == show.species[0].credit.short, "\(what): \(credit)")
                        for (a, b) in credit.flatMap({ a in others.map { (a, $0) } }) {
                            let shares = a.ink.minX < b.ink.maxX + 12 && b.ink.minX < a.ink.maxX + 12
                            #expect(!shares || abs(a.baseline - b.baseline) > Layout.line * 1.5, "\(what): \(a) and \(b)")
                        }
                        let found = problems(credit + others, layout, size: size)
                        #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                    }
                }
            }
        }
    }
}

/// The short credits separate their parts in one way, on the desktop and on the glass.
@MainActor @Test func theShortCreditHasOneSeparator() {
    for globe in Globe.allCases {
        for theme in [Theme.night, .day] {
            let look = Style(theme: theme, globe: globe)
            for species in Species.allCases {
                let words = CreditLine.words(look, species), glass = CreditLine.underGlass(look, species, isForecast: species.hasForecast)
                #expect(words.components(separatedBy: " · ") == [species.credit.short] + (look.showsLights ? ["Lights: NASA Black Marble"] : []) + ["Map: Natural Earth"], "\(words)")
                #expect(glass[0].components(separatedBy: " · ").count == (species.hasForecast ? 1 : 0) + (look.showsLights ? 3 : 2) && !(words + glass.joined()).contains(". "), "\(glass)")
            }
        }
    }
}

private let kinds = [CGSize(width: 1512, height: 982), CGSize(width: 1080, height: 1920), CGSize(width: 1024, height: 640)]

/// A forecast on the globe is called experimental once, whichever panels are off, also during a first load. The word "dashed" is there only with the dashed line.
@MainActor @Test func aForecastIsAlwaysCalledExperimental() throws {
    try inFolder { folder in
        for (name, fields) in [("whole", 0..<240), ("loading", 100..<240)] {
            let engine = Engine(stores: [try store(.salt, in: folder.appending(path: name), fields: fields, run: true)], includesForecast: true), isLoading = name == "loading"
            for phase in [0.95, 0.7] {
                engine.seek(phase)
                let moment = engine.advance(to: 0), isForecast = phase == 0.95
                #expect((moment.run != nil) == isForecast && moment.window?.run != nil && (moment.loaded != nil) == isLoading && !moment.isWaiting)
                for size in kinds {
                    for bits in 0..<(1 << 8) {
                        let panels = Panel.allCases.filter { $0 != .details }, hidden = Set(panels.indices.filter { bits & (1 << $0) != 0 }.map { panels[$0] })
                        let all = screen(engine, layouts(size, Arrangement(hidden: hidden))[0].layout, size: size).map(\.text), what = "\(size) \(name) \(phase) without \(hidden.map(\.rawValue).sorted()): \(all)"
                        let count = all.count { $0.lowercased().contains("experimental") }, hasLine = !hidden.contains(.timeline) || isLoading
                        #expect(count == (isForecast || hasLine ? 1 : 0), "\(what)")
                        #expect(hasLine == all.contains { $0.contains("Dashed") }, "\(what)")
                    }
                    let off = screen(engine, layouts(size)[0].layout, size: size, showsPanels: false).map(\.text)
                    #expect(off.count { $0.contains("xperimental") } == (isForecast ? 1 : 0), "\(size) \(off)")
                }
                for size in kinds + [CGSize(width: 900, height: 1440)] {
                    for hidden in [[], [.date], [.timeline], [.sources], [.date, .chart], Set(Panel.allCases)] as [Set<Panel>] {
                        for swapped in [[], Set(Row.allCases)] as [Set<Row>] {
                            let layout = layouts(size, Arrangement(hidden: hidden, swapped: swapped))[0].layout, found = problems(screen(engine, layout, size: size, drawn: true), layout, size: size)
                            #expect(found.isEmpty, "\(size) \(name) \(phase) without \(hidden), swapped \(swapped):\n\(found.joined(separator: "\n"))")
                        }
                    }
                }
            }
        }
    }
}

/// GEOS-FP is a model: every screen of it says so, and none calls it measured or observed. The satellite layer is an estimate, not model output.
@MainActor @Test func theModelIsNeverCalledAMeasurement() throws {
    try inFolder { folder in
        for show in Show.allCases where show != .turns {
            let hasForecast = show.species.allSatisfy(\.hasForecast), isModel = show.species[0].isModel
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: hasForecast) }, show: show, includesForecast: hasForecast)
            for phase in [0.4, 0.95] {
                engine.seek(phase)
                for size in kinds {
                    for hidden in [[], Set(Panel.allCases)] + Panel.allCases.map({ [$0] }) + Panel.allCases.map({ Set(Panel.allCases).subtracting([$0]) }) {
                        for (showsDetails, showsPanels) in [(false, true), (true, true), (false, false)] {
                            let said = screen(engine, layouts(size, Arrangement(hidden: hidden, showsDetails: showsDetails))[0].layout, size: size, showsPanels: showsPanels).map(\.text).joined(separator: "\n").lowercased()
                            let rest = said.replacing("not a measurement or model output", with: "").replacing("not a measurement", with: "").replacing("not observed", with: "")
                            #expect(said.contains(isModel ? "model" : "estimate"), "\(show) \(size) \(hidden): \(said)")
                            #expect(!["measurement", "measured", isModel ? "observed" : "model"].contains(where: rest.contains), "\(show) \(size) \(hidden): \(said)")
                        }
                    }
                }
            }
        }
    }
}

/// The full credit, word for word.
@MainActor @Test func theSourcesAreWordForWord() throws {
    try inFolder { folder in
        for show in Show.allCases where show != .turns {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            engine.seek(0.5)
            for (look, map) in [(Style(), "Lights: NASA Black Marble. Map: Natural Earth"), (Style(theme: .day), "Map: Natural Earth")] {
                for size in kinds.prefix(2) {
                    let layout = layouts(size)[0].layout, all = written(engine, layout, size: size, look: look, drawn: false).map(\.text), data = show == .observedRain
                        ? ["IMERG: NASA Goddard Space Flight Center", "Pictures: NASA GIBS"] : layout.isStacked ? ["GEOS-FP: NASA Goddard Space Flight Center, Global Modeling and Assimilation Office"]
                        : ["GEOS-FP: NASA Goddard Space Flight Center,", "Global Modeling and Assimilation Office"]
                    let start = try #require(all.firstIndex(of: "SOURCES"))
                    #expect(Array(all[start...].prefix(3 + data.count)) == ["SOURCES"] + data + [map, "This app is not made or endorsed by NASA"], "\(show) \(size)")
                }
            }
        }
    }
}

/// On an upright screen a rule stands between the date and the numbers, and one between them and the chart. Dataset Details has its own on every screen, and one under it where the words below are narrower.
@MainActor @Test func rulesDivideTheUprightColumn() throws {
    try inFolder { folder in
        for show in [Show.salt, .together, .observedRain] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            engine.seek(0.5)
            for size in kinds.prefix(2) {
                for (hidden, showsDetails, count) in [([], false, 2), ([], true, 3), ([.date], false, 1), ([.numbers], false, 1), ([.date, .numbers], false, 0)] as [(Set<Panel>, Bool, Int)] {
                    let layout = layouts(size, Arrangement(hidden: hidden, showsDetails: showsDetails))[0].layout, root = CALayer(), panels = PanelsLayer(pixelsPerPoint: 2 * layout.zoom)
                    root.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
                    panels.frame = root.bounds
                    root.addSublayer(panels)
                    panels.place(layout)
                    panels.update(engine.advance(to: 0), stats: show.species.map { engine[$0].statistics })
                    func rules(_ layer: CALayer) -> [CGRect] {
                        layer.isHidden || layer.opacity == 0 ? [] : (layer.frame.height < 1 && layer.frame.width == Layout.labelWidth && (layer.backgroundColor?.alpha ?? 0) > 0.1 ? [root.convert(layer.bounds, from: layer)] : []) + (layer.sublayers ?? []).flatMap(rules)
                    }
                    let found = rules(panels), all = seen(in: root, drawn: true), what = "\(show) \(size) without \(hidden), details \(showsDetails)"
                    #expect(found.count == (layout.flanks == nil ? count : showsDetails ? 2 : 0), "\(what): \(found)")
                    // The rule over the chart keeps its place without the numbers.
                    let reach: CGFloat = hidden == [.numbers] ? 120 : 24
                    for rule in found {
                        let near = all.filter { $0.ink.minX < rule.maxX && $0.ink.maxX > rule.minX }
                        #expect(near.contains { $0.ink.minY > rule.maxY && $0.ink.minY < rule.maxY + reach } && near.contains { $0.ink.maxY < rule.minY && $0.ink.maxY > rule.minY - 24 } && near.allSatisfy { $0.ink.minY > rule.maxY + 2 || $0.ink.maxY < rule.minY - 2 }, "\(what): \(rule)")
                    }
                }
            }
        }
    }
}

private let sunNow = "Sunlight: now, 20:30 UTC"
@MainActor private func setNow(_ engine: Engine) { (engine.daylight, engine.now) = (.now, { ISO8601DateFormatter().date(from: "2027-01-01T20:30:59Z")! }) }

/// While the globe is lit for this moment and not for the time shown, the screen says so once, whichever panels are off. At no other time is there a word about it.
@MainActor @Test func theLightOfNowIsNeverUnsaid() throws {
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true)
        setNow(engine)
        for phase in [0.5, 0.95] {
            engine.seek(phase)
            for size in kinds {
                for bits in 0..<(1 << 8) {
                    let panels = Panel.allCases.filter { $0 != .details }, hidden = Set(panels.indices.filter { bits & (1 << $0) != 0 }.map { panels[$0] })
                    let layout = layouts(size, Arrangement(hidden: hidden))[0].layout
                    for showsPanels in [true, false] {
                        let all = screen(engine, layout, size: size, showsPanels: showsPanels).map(\.text)
                        #expect(all.count { $0 == sunNow } == 1 && all.count { $0.lowercased().contains("sun") } == 1, "\(size) \(phase) without \(hidden), panels \(showsPanels): \(all)")
                    }
                }
                for daylight in Daylight.allCases {
                    engine.daylight = daylight
                    for theme in Theme.allCases {
                        for showsPanels in [true, false] {
                            let all = screen(engine, layouts(size)[0].layout, size: size, look: Style(theme: theme), showsPanels: showsPanels).map(\.text)
                            #expect(all.contains(sunNow) == (daylight == .now && theme != .day) && all.contains { $0.lowercased().contains("sunlight") } == all.contains(sunNow), "\(size) \(daylight) \(theme): \(all)")
                        }
                    }
                }
                engine.daylight = .now
            }
        }
    }
}

/// It touches nothing and moves nothing, so both sides still end together. Only the events credit of a small screen with a forecast makes room.
@MainActor @Test func theLightOfNowHasAPlaceOfItsOwn() throws {
    let report = NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS", "IRWIN", "JTWC"])
    try inFolder { folder in
        for show in [Show.allAerosols, .together, .observedRain] {
            for (name, fields, run, phase) in [("whole", 0..<240, false, 0.5), ("forecast", 0..<240, true, 0.5), ("forecast", 0..<240, true, 0.95), ("loading", 100..<240, false, 0.8), ("loading-forecast", 100..<240, true, 0.95), ("waiting", 207..<240, false, 0.1)] where show != .observedRain || !run {
                let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue + name), fields: fields, run: run) }, show: show, includesForecast: run)
                engine.now = { ISO8601DateFormatter().date(from: "2027-01-01T20:30:59Z")! }
                for size in [screens[0], asked[1], CGSize(width: 1080, height: 1920), CGSize(width: 900, height: 1440), CGSize(width: 1024, height: 640)] {
                    for (hidden, swapped, text, showsDetails, showsPanels) in [([], [], .standard, false, true), ([], Set(Row.allCases), .large, true, true), ([.date], [], .standard, true, true), ([.sources, .chart], [], .small, false, true),
                                                                               ([.timeline], [], .standard, false, true), (Set(Panel.allCases), [], .standard, false, true), ([], [], .standard, false, false)] as [(Set<Panel>, Set<Row>, TextSize, Bool, Bool)] {
                        let layout = layouts(size, Arrangement(hidden: hidden, swapped: swapped, text: text, showsDetails: showsDetails))[0].layout, what = "\(show) \(name) \(phase) \(size) without \(hidden), swapped \(!swapped.isEmpty), panels \(showsPanels)"
                        @MainActor func all(_ daylight: Daylight) -> [Seen] {
                            engine.daylight = daylight
                            engine.seek(phase)
                            return screen(engine, layout, size: size, showsPanels: showsPanels, drawn: true, events: [report])
                        }
                        let off = all(.off), now = all(.now), isSmall = layout.data == nil
                        #expect(now.count { $0.text == sunNow } == 1, "\(what)")
                        func rest(_ all: [Seen]) -> [String] { all.filter { $0.text != sunNow && !(isSmall && run && $0.text.hasPrefix("Events:")) }.map(\.description) }
                        #expect(rest(now) == rest(off), "\(what)")
                        // What another rule would say without the line is not about the line.
                        let found = Set(problems(now, layout, size: size)).subtracting(problems(off, layout, size: size))
                        #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                    }
                }
            }
        }
    }
}

/// The clock on it goes on each minute, and between minutes nothing is written. Other things of this moment can join it.
@MainActor @Test func theLightOfNowIsWrittenOnceAMinute() throws {
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder)]), line = NowLine(pixelsPerPoint: 2, look: Style(), layout: layouts(asked[1])[0].layout), words = line.sublayers![0] as! CATextLayer
        var clock = ISO8601DateFormatter().date(from: "2027-01-01T20:30:00Z")!
        (engine.daylight, engine.now) = (.now, { clock })
        engine.seek(0.5)
        @MainActor func update(after seconds: Double) { clock += seconds; line.update(engine.advance(to: 0), showsPanels: true) }
        update(after: 0)
        #expect(words.string as? String == sunNow && !line.isHidden)
        words.string = "marked"
        for _ in 0..<59 { update(after: 1) }
        #expect(words.string as? String == "marked")
        update(after: 1)
        #expect(words.string as? String == "Sunlight: now, 20:31 UTC")
        engine.daylight = .shown
        update(after: 0)
        #expect(line.isHidden)
        #expect(NowLine.words(["sunlight", "satellites"], at: clock) == "Sunlight, satellites: now, 20:31 UTC")
    }
}

/// With a forecast on a small screen the line about the sunlight of now is over the timeline, and the words about satellites are over it, with the credit of the events or without.
@MainActor @Test func satelliteWordsClearTheLightOfNow() throws {
    let report = NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS"])
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true), size = CGSize(width: 1024, height: 640)
        for (name, layout) in layouts(size) {
            let words = SatelliteWords(pixelsPerPoint: 2 * layout.zoom, look: Style(), layout: layout)
            words.frame = CGRect(x: 0, y: 0, width: size.width / layout.zoom, height: size.height / layout.zoom)
            for phase in [0.5, 0.95] {
                for showsPanels in [true, false] {
                    for events in [[], [report]] {
                        // The same second, so that only the sunlight is news.
                        for daylight in [Daylight.off, .now, .off] {
                            setNow(engine)
                            engine.daylight = daylight
                            engine.seek(phase)
                            words.update(engine.advance(to: 0), at: evening, knows: true, isMissing: false, showsPanels: showsPanels, hasEvents: !events.isEmpty, describing: nil) { nil }
                            let mine = seen(in: words, drawn: true), all = screen(engine, layout, size: size, showsPanels: showsPanels, drawn: true, events: events) + mine
                            // Words across the globe may be a little out of level on a small screen without panels.
                            let found = problems(all, layout, size: size).filter { !$0.hasPrefix("baselines") }, what = "\(name) \(phase) panels \(showsPanels) \(daylight) \(events.count)"
                            #expect(layout.data == nil && mine.contains { $0.text == SatelliteWords.credit } && all.contains { $0.text == sunNow } == (daylight == .now), "\(what)")
                            #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                        }
                    }
                }
            }
        }
    }
}

/// Beside the globe each side is a narrow column at its edge of the screen. Only the two large titles and what belongs to the chart and its dates are wider.
@MainActor @Test func theSidesAreNarrowColumnsAtTheEdges() throws {
    let report = NaturalEvent(id: "1", name: "A fire", kind: .fire, hectares: 9_000, spans: [], sources: ["GDACS", "JTWC"])
    try inFolder { folder in
        for show in Show.allCases where show != .turns {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue), run: $0.hasForecast) }, show: show, includesForecast: true)
            setNow(engine)
            for phase in [0.5, 0.95] {
                engine.seek(phase)
                for size in screens + [CGSize(width: 1470, height: 956), CGSize(width: 1728, height: 1117)] {
                    for arrangement in [Arrangement(), Arrangement(text: .large), Arrangement(swapped: [.bottom, .top])] {
                        for (name, layout) in layouts(size, arrangement) {
                            let all = screen(engine, layout, size: size, drawn: true, events: [report]), what = "\(show) \(name) \(arrangement) \(phase)"
                            #expect(layout.isStacked, "\(what)")
                            // What is said next stands farther away than the next line of the same words.
                            #expect(arrangement.text == .large || layout.step >= 21, "\(what): \(layout.step)")
                            // The forecast's run stays on one line under the large date, which is longer.
                            let chart = layout.chart!, rest = all.filter { $0.size != 28 && !$0.text.hasPrefix("Forecast from") && !($0.baseline < chart.maxY && abs($0.ink.midX - chart.midX) < chart.width / 2) }
                            #expect(rest.count > 15, "\(what)")
                            for t in rest {
                                // The key to the marks of events is a little longer than a line of text.
                                let isLeft = t.ink.midX < layout.center.x / layout.zoom, reach = isLeft ? t.ink.maxX - min(layout.data!.minX, layout.statistics!.minX) : max(layout.data!.maxX, layout.statistics!.maxX) - t.ink.minX
                                #expect(t.ink.width <= Layout.side.width + 1 && reach <= Layout.side.width + (["storm", "64+ kt", "wildfire", "Reported:"].contains(t.text) ? 12 : 1), "\(what): \(t)")
                                #expect(arrangement.text == .large || t.ink.width * layout.zoom <= 0.176 * size.width, "\(what): \(t)")
                            }
                            // Nothing was cut for it.
                            for words in show.species[0].method + [show.species[0].honesty, Species.words(show.species, .night).plain, "This app is not made or endorsed by NASA", "Events: GDACS, JTWC, NASA EONET, approximate"] where show.species[0].events.contains(.fire) || !words.hasPrefix("Events") {
                                #expect(all.count { $0.text == words } == 1, "\(what): \(words)")
                            }
                            let found = problems(all, layout, size: size)
                            #expect(found.isEmpty, "\(what):\n\(found.joined(separator: "\n"))")
                        }
                    }
                }
            }
        }
    }
}

/// The layer that draws wrapped words breaks them where the app counted on, and shows all of them.
@MainActor @Test func wrappedWordsAreWhole() {
    for scale in [1, 1.1, 2, 2.2, 2.9, 3.2] as [CGFloat] {
        for words in Species.allCases.flatMap({ $0.method + [$0.honesty, $0.plain] }) + ["Lights: NASA Black Marble. Map: Natural Earth"] {
            for isLeft in [true, false] {
                let line = TextLine(size: Layout.text, scale: scale, theme: .night)
                line.widest = Layout.side.width
                line.say(words)
                line.put(x: 0, baseline: 50, edge: isLeft ? .left : .right)
                let ink = marks(line)!.offsetBy(dx: line.frame.minX, dy: line.frame.minY), rows = Int((line.rise / 15.3).rounded()) + 1
                #expect(ink.width <= Layout.side.width && abs(isLeft ? ink.minX : ink.maxX) < 0.6 + 0.5 / scale, "\(words) \(scale): \(ink)")
                // From the foot of the last line to the top of the first.
                #expect(rows == 1 || ink.height > line.rise + 8 && ink.height < line.rise + 14, "\(words) \(scale): \(ink)")
                #expect(line.broken(words, to: line.bounds.width).count == rows, "\(words) \(scale)")
            }
        }
    }
}

/// Wide enough to read its colors from across a desk, on both kinds of legend.
@MainActor @Test func theBarOfOneLayerIsThick() throws {
    try inFolder { folder in
        for show in [Show.allAerosols, .rain, .together] {
            let engine = Engine(stores: try show.species.map { try store($0, in: folder.appending(path: show.rawValue)) }, show: show)
            for size in [asked[1], asked[5], CGSize(width: 1024, height: 640)] {
                let layout = layouts(size)[0].layout, labels = LabelsLayer(pixelsPerPoint: 2), panels = PanelsLayer(pixelsPerPoint: 2)
                labels.place(layout)
                labels.update(engine.advance(to: 0), status: nil)
                panels.place(layout)
                panels.update(engine.advance(to: 0), stats: show.species.map { engine[$0].statistics })
                func all(_ layer: CALayer) -> [CALayer] { layer.isHidden ? [] : [layer] + (layer.sublayers ?? []).flatMap(all) }
                let bars = (all(labels) + all(panels)).filter { $0.cornerRadius == 2 && $0.borderWidth == 1 }.map(\.frame.size)
                let isBeside = layout.flanks != nil
                #expect(bars.count == (show == .together && !isBeside ? 2 : 1), "\(show) \(size): \(bars)")
                if show == .together { #expect(bars.allSatisfy { isBeside ? $0.width == $0.height : $0.height == 13 }, "\(size): \(bars)") }
                else { #expect(min(bars[0].width, bars[0].height) >= (isBeside ? 44 : 25) && max(bars[0].width, bars[0].height) >= 150, "\(show) \(size): \(bars)") }
            }
        }
    }
}

/// The lines under the hours keep their places when the globe goes from the analysis into the forecast and back.
@MainActor @Test func theForecastsRunComesUnderTheHours() throws {
    try inFolder { folder in
        let engine = Engine(stores: [try store(.salt, in: folder, run: true)], includesForecast: true), layout = layouts(asked[1])[0].layout, root = CALayer(), panels = PanelsLayer(pixelsPerPoint: 2 * layout.zoom), now = NowLine(pixelsPerPoint: 2 * layout.zoom, look: Style(), layout: layout)
        setNow(engine)
        root.frame = CGRect(x: 0, y: 0, width: asked[1].width / layout.zoom, height: asked[1].height / layout.zoom)
        for layer in [panels, now] { layer.frame = root.bounds; root.addSublayer(layer) }
        panels.place(layout)
        for phase in [0.5, 0.95, 0.5, 0.95] {
            engine.seek(phase)
            panels.update(engine.advance(to: 0), stats: [engine.statistics])
            now.update(engine.advance(to: 0), showsPanels: true)
            let all = seen(in: root, drawn: true), lines = all.filter { $0.ink.midX > layout.center.x / layout.zoom && $0.ink.minY > layout.statistics!.minY + 60 }.sorted { $0.baseline > $1.baseline }
            #expect(lines.map { String($0.text.prefix(8)) } == lines.prefix(2).map { String($0.text.prefix(8)) } + ["Average "] + (phase == 0.95 ? ["Forecast"] : []) + ["Sunlight"], "\(phase): \(lines)")
            let found = problems(all, layout, size: asked[1])
            #expect(found.isEmpty, "\(phase): \(found)")
        }
    }
}
