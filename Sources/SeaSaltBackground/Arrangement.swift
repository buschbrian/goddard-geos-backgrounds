import Foundation
import CoreGraphics

/// The parts of the words beside the globe that can be turned off one by one.
enum Panel: String, CaseIterable {
    case dataset, details, date, legend, numbers, chart, timeline, method, sources

    var name: String {
        switch self {
        case .dataset: "Dataset"
        case .details: "Dataset Details"
        case .date: "Date"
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

/// How large the words beside the globe and the names on it are. Standard is as large as the room beside a full globe allows.
enum TextSize: String, CaseIterable {
    case small, standard, large
    var name: String { self == .small ? "Small" : self == .standard ? "Standard" : "Large" }
    var factor: CGFloat { self == .small ? 0.8 : self == .standard ? 1 : 1.2 }
}

enum GlobeSize: String, CaseIterable {
    case small, medium, full
    var name: String { self == .small ? "Small" : self == .medium ? "Medium" : "Full" }
    var factor: CGFloat { self == .small ? 0.7 : self == .medium ? 0.85 : 1 }
}

/// What the 30-day chart draws once a home city is set.
enum ChartSubject: String, CaseIterable {
    case global, home
    var name: String { self == .global ? "Global Mean" : "Home City" }
}

/// Which panels are shown, which rows have their sides the other way around, and how large everything is.
struct Arrangement: Equatable {
    var hidden: Set<Panel> = [], swapped: Set<Row> = [], text = TextSize.standard, globe = GlobeSize.full, chart = ChartSubject.home
    /// Dataset Details is off unless chosen, so it is kept apart from what people have hidden.
    var showsDetails = false
    func shows(_ panel: Panel) -> Bool { panel == .details ? showsDetails : !hidden.contains(panel) }
    mutating func toggle(_ panel: Panel) { if panel == .details { showsDetails.toggle() } else { hidden.formSymmetricDifference([panel]) } }

    private static let keys = (hidden: "hiddenPanels", swapped: "swappedPanels", text: "textSize", globe: "globeSize", chart: "chartShows", details: "showsDatasetDetails")
    init(hidden: Set<Panel> = [], swapped: Set<Row> = [], text: TextSize = .standard, globe: GlobeSize = .full, chart: ChartSubject = .home, showsDetails: Bool = false) { (self.hidden, self.swapped, self.text, self.globe, self.chart, self.showsDetails) = (hidden, swapped, text, globe, chart, showsDetails) }
    init(in settings: UserDefaults) {
        hidden = Set((settings.stringArray(forKey: Self.keys.hidden) ?? []).compactMap(Panel.init))
        swapped = Set((settings.stringArray(forKey: Self.keys.swapped) ?? []).compactMap(Row.init))
        text = settings.string(forKey: Self.keys.text).flatMap(TextSize.init) ?? .standard
        globe = settings.string(forKey: Self.keys.globe).flatMap(GlobeSize.init) ?? .full
        chart = settings.string(forKey: Self.keys.chart).flatMap(ChartSubject.init) ?? .home
        showsDetails = settings.bool(forKey: Self.keys.details)
    }
    func save(in settings: UserDefaults) {
        settings.set(hidden.map(\.rawValue).sorted(), forKey: Self.keys.hidden)
        settings.set(swapped.map(\.rawValue).sorted(), forKey: Self.keys.swapped)
        settings.set(text.rawValue, forKey: Self.keys.text)
        settings.set(globe.rawValue, forKey: Self.keys.globe)
        settings.set(chart.rawValue, forKey: Self.keys.chart)
        settings.set(showsDetails, forKey: Self.keys.details)
    }
}
