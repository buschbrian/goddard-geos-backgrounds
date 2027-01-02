import Foundation
import SaltCore

/// The one cell of the model's grid that holds a place. A value stands at the middle of its cell, as the shader draws it:
/// column 0 at 180W, 0.3125° apart and around the date line, and row 0 at 90S, 0.25° apart. The rows at the poles are half as tall.
struct GridCell: Equatable {
    let column: Int, row: Int
    /// Of the place itself. A cell can reach past a latitude that its middle is on.
    let latitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        let columns = Int(SALT_COLUMNS), east = Int(((longitude + 180) / 0.3125 + 0.5).rounded(.down))
        column = (east % columns + columns) % columns
        row = min(max(Int(((latitude + 90) / 0.25 + 0.5).rounded(.down)), 0), Int(SALT_ROWS) - 1)
    }
    init(_ place: Place) { self.init(latitude: place.latitude, longitude: place.longitude) }
}

extension Species {
    /// Whether the numbers are about the place in this cell. A value where the estimate is not complete could not be told from none.
    func counts(_ cell: GridCell) -> Bool { abs(cell.latitude) <= Double(countedLatitude) }
}

/// The value of one cell in each stored field of a layer, read once in the background and kept for the next start.
@MainActor
final class HomeCache {
    /// Posted when values have arrived, for a picture that nothing else would draw again.
    static let arrived = Notification.Name("sea-salt.home-values")
    private let store: FieldStore
    private let queue = DispatchQueue(label: "sea-salt.home", qos: .utility)
    private var cell: GridCell?
    private(set) var kept: KeptNumbers?
    private var asked: Set<FieldID> = []
    private var last: (window: FieldWindow, stored: Int)?
    /// Analysis only. Forecast fields are kept apart, so they cannot reach the 30-day line.
    private(set) var values: [ModelStep: Float] = [:]
    private var forecasts: [FieldID: Float] = [:]
    /// The files each was read from.
    private var sources: [FieldID: [FileStamp?]] = [:]
    private(set) var revision = 0

    init(store: FieldStore) { self.store = store }

    /// The field is no longer here. What comes in its place is read again.
    func forget(_ id: FieldID) {
        (last, forecasts[id], sources[id]) = (nil, nil, nil)
        if id.run == nil { values[id.step] = nil }
        asked.remove(id)
        revision += 1
    }

    /// The field comes from these files now. A value from others stays until the new one is here.
    func check(_ id: FieldID, against source: [FileStamp?]) {
        guard let known = sources[id], known != source else { return }
        (last, sources[id]) = (nil, nil)
        asked.remove(id)
    }

    nonisolated static func value(in file: URL, of species: Species, at cell: GridCell) -> Float? {
        guard let data = FieldStore.read(file, of: species) else { return nil }
        return Float(data.bytes.loadUnaligned(fromByteOffset: (cell.row * Int(SALT_COLUMNS) + cell.column) * 2, as: Float16.self))
    }

    func value(_ id: FieldID) -> Float? { !store.has(id) ? nil : id.run == nil ? values[id.step] : forecasts[id] }

    private func fields(in window: FieldWindow) -> [FieldID] { window.steps.map(window.id) + window.forecast }

    /// Another cell starts again from nothing.
    private func turn(to cell: GridCell) {
        guard cell != self.cell else { return }
        (self.cell, asked, last, values, forecasts, sources) = (cell, [], nil, [:], [:], [:])
        kept = KeptNumbers("home.kept", about: ["\(cell.column) \(cell.row)"], in: store)
        revision += 1
    }

    func prepare(_ window: FieldWindow, at cell: GridCell) {
        turn(to: cell)
        guard store.species.counts(cell) else { return }
        let stored = store.available.count + (window.run.flatMap(store.forecast)?.available.count ?? 0)
        guard last?.window != window || last?.stored != stored else { return }
        last = (window, stored)
        let files = fields(in: window).compactMap { id in store.has(id) && !asked.contains(id) ? store.file(id).map { (id: id, url: $0) } : nil }
        guard !files.isEmpty else { return }
        asked.formUnion(files.map(\.id))
        let species = store.species, kept = kept!
        queue.async {
            let read = files.map { file in
                (file.id, KeptNumbers.stamp(file.url), autoreleasepool { kept.numbers(of: file.url) { Self.value(in: file.url, of: species, at: cell).map { [$0.bitPattern] } } }.map { Float(bitPattern: $0[0]) })
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.keep(read, at: cell) } }
            kept.save()
        }
    }

    /// For stills, which cannot wait.
    func computeNow(_ window: FieldWindow, at cell: GridCell) {
        turn(to: cell)
        guard store.species.counts(cell) else { return }
        let here = fields(in: window).filter(store.has)
        asked.formUnion(here)
        keep(here.map { id in (id, nil, store.file(id).flatMap { Self.value(in: $0, of: store.species, at: cell) }) }, at: cell)
    }

    private func keep(_ read: [(FieldID, [FileStamp?]?, Float?)], at cell: GridCell) {
        guard cell == self.cell else { return }
        // A field lost while it was being read is no longer asked for.
        for (id, source, value) in read where asked.contains(id) {
            // Gone or damaged, it is given up here and read when it has been downloaded again.
            guard let value else {
                asked.remove(id)
                last = nil
                store.recheck(id)
                continue
            }
            if id.run == nil { values[id.step] = value } else { forecasts[id] = value }
            sources[id] = source
        }
        revision += 1
        NotificationCenter.default.post(name: Self.arrived, object: self)
    }
}

/// Kept until a value or a layer is another one.
struct HomeWords {
    private var layers: [Species] = [], values: [Float?] = []
    private(set) var text = "", widest = ""
    /// How often they were made.
    private(set) var made = 0

    mutating func match(_ layers: [Species], _ values: [Float?]) {
        guard layers != self.layers || values != self.values else { return }
        (self.layers, self.values) = (layers, values)
        func line(_ numbers: [String]) -> String {
            zip(layers, numbers).map { layers.count > 1 ? "\($0.name) \($1)" : $1 }.joined(separator: " · ")
        }
        text = line(zip(layers, values).map { layer, value in value.map { layer.here($0) + layer.shareUnit } ?? "—" })
        widest = line(layers.map { ($0.isModel ? $0.peak($0.top) : $0.here(0)) + $0.shareUnit })
        made += 1
    }
}

extension Engine {
    /// What stands under the home's name: the model's value in its cell for the field the date is about. A dash where there is none. Nil while a first load waits.
    func homeNote(_ moment: Moment, at home: Place) -> PlacesLayer.Note? {
        guard !moment.isWaiting, let window = moment.window else { return nil }
        let id = window.shown(at: moment.phase), cell = GridCell(home), layers = moment.layers
        homeWords.match(layers, layers.map { layer in
            let cache = self[layer].home
            cache.prepare(window, at: cell)
            return cache.value(id)
        })
        return .init(text: homeWords.text, widest: homeWords.widest, strength: moment.captions)
    }
}
