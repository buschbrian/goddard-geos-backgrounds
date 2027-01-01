import Foundation

/// The parts of the words beside the globe that can be turned off one by one.
enum Panel: String, CaseIterable {
    case dataset, date, legend, numbers, chart, timeline, method, sources

    var name: String {
        switch self {
        case .dataset: "Dataset"
        case .date: "Date and Maximum"
        case .legend: "Legend"
        case .numbers: "Global Numbers"
        case .chart: "30-Day Chart"
        case .timeline: "Timeline"
        case .method: "How It Is Made"
        case .sources: "Sources"
        }
    }
}

/// The two sides of each row have the same size, so they can change places and never overlap.
enum Row: String, CaseIterable {
    case top, middle, bottom

    var name: String {
        switch self {
        case .top: "Dataset and Date"
        case .middle: "Legend and Numbers"
        case .bottom: "Sources and Timeline"
        }
    }
}

/// Which panels are shown, and which rows have their sides the other way around.
struct Arrangement: Equatable {
    var hidden: Set<Panel> = [], swapped: Set<Row> = []

    private static let keys = (hidden: "hiddenPanels", swapped: "swappedPanels")
    init(hidden: Set<Panel> = [], swapped: Set<Row> = []) { (self.hidden, self.swapped) = (hidden, swapped) }
    init(in settings: UserDefaults) {
        hidden = Set((settings.stringArray(forKey: Self.keys.hidden) ?? []).compactMap(Panel.init))
        swapped = Set((settings.stringArray(forKey: Self.keys.swapped) ?? []).compactMap(Row.init))
    }
    func save(in settings: UserDefaults) {
        settings.set(hidden.map(\.rawValue).sorted(), forKey: Self.keys.hidden)
        settings.set(swapped.map(\.rawValue).sorted(), forKey: Self.keys.swapped)
    }
}
