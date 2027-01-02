import Foundation

/// Less memory and less drawing, for an older or smaller Mac. It never changes a field, a number or a color scale.
enum Lighter: String, CaseIterable, Sendable {
    case automatic, on, off

    var name: String { rawValue.capitalized }
    /// Automatic is on with 8 GB of memory or less.
    func isOn(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        switch self {
        case .automatic: memory <= 8 << 30
        case .on: true
        case .off: false
        }
    }

    /// The share of full detail the globe is drawn at, each way. Words are never drawn with less.
    static func detail(isOn: Bool, size: CGSize, scale: CGFloat) -> CGFloat {
        isOn && size.width * scale * size.height * scale > 3840 * 2160 ? 0.75 : 1
    }
}

/// Whether the Mac is hot or short of memory, as macOS tells every app.
@MainActor
final class Pressure {
    /// Where the news comes from. It may come at any time after the start, on the main thread.
    struct Source {
        let start: @MainActor (_ heat: @escaping @MainActor (ProcessInfo.ThermalState) -> Void, _ memory: @escaping @MainActor (DispatchSource.MemoryPressureEvent) -> Void) -> Void

        static let system = Source { heat, memory in
            NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { heat(ProcessInfo.processInfo.thermalState) }
            }
            heat(ProcessInfo.processInfo.thermalState)
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { memory(source.data) } }   // which also keeps it
            source.activate()
        }
    }

    private var isHot = false, isShort = false
    private let onChange: () -> Void
    var isOn: Bool { isHot || isShort }

    init(_ source: Source = .system, onChange: @escaping () -> Void) {
        self.onChange = onChange
        source.start({ [weak self] state in self?.change { $0.isHot = state == .serious || state == .critical } },
                     { [weak self] event in self?.change { $0.isShort = !event.isDisjoint(with: [.warning, .critical]) } })
    }

    private func change(_ body: (Pressure) -> Void) {
        let old = isOn
        body(self)
        if isOn != old { onChange() }
    }
}
