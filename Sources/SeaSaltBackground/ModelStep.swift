import Foundation

/// One 3-hourly GEOS-FP average, named by its center time (01:30, 04:30 ... 22:30 UTC).
struct ModelStep: Hashable, Comparable, Strideable {
    static let seconds = 10_800
    let index: Int

    init(index: Int) { self.index = index }

    init?(date: Date) {
        let offset = Int(date.timeIntervalSince1970.rounded()) - Self.seconds / 2
        guard offset % Self.seconds == 0 else { return nil }
        index = offset / Self.seconds
    }

    var date: Date { Date(timeIntervalSince1970: Double(index * Self.seconds + Self.seconds / 2)) }

    /// The server counts days from year 1 with GrADS's calendar, one day ahead of the usual count.
    var serverDays: Double { date.timeIntervalSince1970 / 86_400 + 719_164 }

    var fileName: String { Self.fileFormat.string(from: date) + ".f16" }
    var label: String { Self.labelFormat.string(from: date) }
    var dayLabel: String { Self.dayFormat.string(from: date) }

    static func < (a: Self, b: Self) -> Bool { a.index < b.index }
    func distance(to other: Self) -> Int { other.index - index }
    func advanced(by n: Int) -> Self { Self(index: index + n) }

    // Fixed after creation, so downloads and drawing can share them across threads.
    static let fileFormat = format("yyyyMMdd_HHmm")
    static let catalogFormat = format("HH:mm'z'ddMMMyyyy")
    private static let labelFormat = format("d MMM yyyy  HH:mm 'UTC'")
    private static let dayFormat = format("d MMM")

    private static func format(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = pattern
        return f
    }
}

/// 136 consecutive fields: 17 days.
struct FieldWindow: Equatable {
    static let count = 136
    let newest: ModelStep
    var oldest: ModelStep { newest.advanced(by: 1 - Self.count) }
    var steps: ClosedRange<ModelStep> { oldest...newest }

    /// The two adjacent fields around a point in the loop, and the blend between them.
    func bracket(at phase: Double) -> (a: ModelStep, b: ModelStep, mix: Double) {
        let position = min(max(phase, 0), 1) * Double(Self.count - 1)
        let i = min(Int(position), Self.count - 2)
        return (oldest.advanced(by: i), oldest.advanced(by: i + 1), position - Double(i))
    }
}
