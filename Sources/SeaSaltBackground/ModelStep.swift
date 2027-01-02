import Foundation

/// One 3-hourly GEOS-FP field, named by its time: the center of an average (01:30, 04:30 ... 22:30 UTC),
/// or an instant (00:00, 03:00 ... 21:00 UTC). A layer's steps all share one offset.
/// An average covers the three hours around its time, or for clouds only the middle one.
struct ModelStep: Hashable, Comparable, Strideable {
    static let seconds = 10_800
    let index: Int

    let offset: Int

    init(index: Int, offset: Int = Self.seconds / 2) {
        self.index = index
        self.offset = offset
    }

    init?(date: Date, offset: Int = Self.seconds / 2) {
        let since = Int(date.timeIntervalSince1970.rounded()) - offset
        guard since % Self.seconds == 0 else { return nil }
        self.init(index: since / Self.seconds, offset: offset)
    }

    var date: Date { Date(timeIntervalSince1970: Double(index * Self.seconds + offset)) }

    /// The server counts days from 1-1-1 in the Julian calendar, and in the Gregorian one since 1582.
    var serverDays: Double { date.timeIntervalSince1970 / 86_400 + 719_164 }

    var fileName: String { Self.fileFormat.string(from: date) + ".f16" }
    /// The day and, for an average, the three hours it covers, or for an instant its time.
    var label: String { label(hours: offset == 0 ? 0 : 3) }
    func label(hours: Int) -> String {
        guard hours != 0 else { return Self.labelFormat.string(from: date) }
        let hour = (index * Self.seconds + offset - hours * 1800) % 86_400 / 3600
        return String(format: "%@  %02d:00–%02d:00 UTC", Self.dateFormat.string(from: date), hour, hour + hours)
    }
    /// The label in two parts: the day, and the time.
    func labelParts(hours: Int) -> (day: String, time: String) {
        let day = Self.dateFormat.string(from: date)
        return (day, String(label(hours: hours).dropFirst(day.count + 2)))
    }
    var dayLabel: String { Self.dayFormat.string(from: date) }

    static func < (a: Self, b: Self) -> Bool { a.index < b.index }
    func distance(to other: Self) -> Int { other.index - index }
    func advanced(by n: Int) -> Self { Self(index: index + n, offset: offset) }

    // Fixed after creation, so downloads and drawing can share them across threads.
    static let fileFormat = format("yyyyMMdd_HHmm")
    static let catalogFormat = format("HH:mm'z'ddMMMyyyy")
    static let catalogHourFormat = format("HH'z'ddMMMyyyy")   // the server drops zero minutes
    static let labelFormat = format("d MMM yyyy  HH:mm 'UTC'")
    static let dateFormat = format("d MMM yyyy")
    private static let dayFormat = format("d MMM")

    static func format(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = pattern
        return f
    }
}

/// A GEOS-FP forecast, named by its start time. Its first field is centered 90 minutes before that.
struct ForecastRun: Hashable, Comparable {
    let first: ModelStep

    /// The 00 UTC run of the day, the one that reaches 10 days. Those of 06, 12 and 18 UTC stop too soon to
    /// give 5 days beyond the newest analysis.
    init(dayOf step: ModelStep) {
        let perDay = 86_400 / ModelStep.seconds
        first = ModelStep(index: step.index / perDay * perDay - 1)
    }

    init?(name: String) {
        guard let date = Self.nameFormat.date(from: name) else { return nil }
        self.init(dayOf: ModelStep(index: Int(date.timeIntervalSince1970) / ModelStep.seconds))
        guard self.name == name else { return nil }
    }

    var start: Date { Date(timeIntervalSince1970: Double((first.index + 1) * ModelStep.seconds)) }
    var name: String { Self.nameFormat.string(from: start) }
    var label: String { ModelStep.labelFormat.string(from: start) }
    /// What the screen says about it.
    var words: String { "Forecast from " + label.replacing("  ", with: ", ") }

    static func < (a: Self, b: Self) -> Bool { a.first < b.first }
    private static let nameFormat = ModelStep.format("yyyyMMdd_HH")
}

/// Which field, and where it came from. The same hour in an analysis and in a run are two different fields.
struct FieldID: Hashable {
    let step: ModelStep
    var run: ForecastRun?

    /// The renderer's number for it, below 2 to the 41st.
    var number: Int64 { Int64(step.index) + Int64(run.map { $0.first.index + 1 } ?? 0) << 20 }
}

/// Two neighboring fields, which one movement joins.
struct FieldPair: Hashable {
    let a: FieldID, b: FieldID
    var number: Int64 { b.number * 2 + (a.run == nil ? 0 : 1) }
}

/// 240 consecutive fields of analysis: 30 days. With a run, 40 forecast fields (5 days) follow.
struct FieldWindow: Equatable {
    static let days = 30
    static let count = days * 86_400 / ModelStep.seconds
    static let forecastCount = 40
    let newest: ModelStep
    var run: ForecastRun?
    var oldest: ModelStep { newest.advanced(by: 1 - Self.count) }
    /// Analysis only.
    var steps: ClosedRange<ModelStep> { oldest...newest }
    /// The last field in the loop, forecast included.
    var last: ModelStep { run == nil ? newest : newest.advanced(by: Self.forecastCount) }
    var forecast: [FieldID] { run == nil ? [] : (1...Self.forecastCount).map { id(newest.advanced(by: $0)) } }
    /// Steps from each field to the next in the whole loop.
    var intervals: Int { oldest.distance(to: last) }
    /// Length of the loop, where 1 is the analysis.
    var span: Double { Double(oldest.distance(to: last)) / Double(Self.count - 1) }
    /// Where the analysis ends, in the loop.
    var boundary: Double { 1 / span }

    /// Up to the newest analysis every field is an analysis, whatever the run also holds.
    func id(_ step: ModelStep) -> FieldID { FieldID(step: step, run: step > newest ? run : nil) }
    /// This step and the next.
    func pair(_ step: ModelStep) -> FieldPair { FieldPair(a: id(step), b: id(step.advanced(by: 1))) }

    /// The field that dates and numbers describe: the nearest, but the forecast as soon as any of it shows.
    func shown(at phase: Double) -> FieldID {
        let p = bracket(at: phase)
        return id(p.mix < (p.a == newest ? .leastNonzeroMagnitude : 0.5) ? p.a : p.b)
    }

    /// The two adjacent fields around a point in the loop, and the blend between them.
    func bracket(at phase: Double) -> (a: ModelStep, b: ModelStep, mix: Double) {
        let position = min(max(phase, 0), 1) * Double(intervals)
        let i = min(Int(position), intervals - 1)
        return (oldest.advanced(by: i), oldest.advanced(by: i + 1), position - Double(i))
    }

    /// The time at a point in the loop, between the times of the fields around it.
    func date(at phase: Double) -> Date {
        let p = bracket(at: phase)
        return p.a.date.addingTimeInterval(p.mix * Double(ModelStep.seconds))
    }
}
