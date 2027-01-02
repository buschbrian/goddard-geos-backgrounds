import Foundation
import SaltCore

/// Which file this is and when it was last touched. Any write, and any other file in its place, gives another one.
struct FileStamp: Codable, Equatable {
    let number: UInt64, size: Int64, written: [Int], changed: [Int]

    init?(_ file: URL) {
        var about = stat()
        guard stat(file.path(percentEncoded: false), &about) == 0 else { return nil }
        (number, size) = (about.st_ino, about.st_size)
        (written, changed) = ([about.st_mtimespec.tv_sec, about.st_mtimespec.tv_nsec], [about.st_ctimespec.tv_sec, about.st_ctimespec.tv_nsec])
    }
}

/// What was worked out from each stored field, kept in the layer's folder so that a start does not read every field again.
/// An entry counts only for the very file it was read from, and the whole only for this build of the app on this macOS, as another could round differently.
/// Used from one queue.
final class KeptNumbers: @unchecked Sendable {
    private struct Entry: Codable { let field: [FileStamp?], numbers: [UInt32] }
    private struct Book: Codable { let about: [String], entries: [String: Entry] }

    private let file: URL, about: [String], isReadOnly: Bool
    private var entries: [String: Entry]?
    private var isChanged = false
    /// How many fields had to be read.
    private(set) var reads = 0

    /// This macOS and this build of the app.
    static func maker(system: String = ProcessInfo.processInfo.operatingSystemVersionString, build: URL? = Bundle.main.executableURL) -> [String] {
        [system, build.flatMap(FileStamp.init).map { "\($0)" } ?? UUID().uuidString]
    }
    private static let own = maker()

    @MainActor init(_ name: String, about: [String] = [], in store: FieldStore, maker: [String]? = nil) {
        file = store.folder.appending(path: name)
        self.about = (maker ?? Self.own) + [store.species.variable] + about
        isReadOnly = store.isReadOnly
    }

    /// The bits of the numbers of a field, read only if they are not known. Nil if the field cannot be read.
    func numbers(of field: URL, or read: () -> [UInt32]?) -> [UInt32]? {
        let all = entries ?? load(), name = field.pathComponents.suffix(2).joined(separator: "/"), stamp = Self.stamp(field)
        entries = all
        if let known = all[name], known.field == stamp { return known.numbers }
        reads += 1
        guard let numbers = read() else { return nil }
        // Only if it is still the same file that was there before it was read.
        if stamp != [nil, nil], Self.stamp(field) == stamp {
            entries![name] = Entry(field: stamp, numbers: numbers)
            isChanged = true
        }
        return numbers
    }

    /// Of the plain file and the packed one.
    static func stamp(_ field: URL) -> [FileStamp?] { [field, FieldStore.packedFile(field)].map(FileStamp.init) }

    private func load() -> [String: Entry] {
        // A whole book is some tens of kilobytes.
        guard let size = FileStamp(file)?.size, size < 1_000_000, let data = try? Data(contentsOf: file), data.count > 4, Self.checksum(data.dropFirst(4)) == data.prefix(4),
              let book = try? PropertyListDecoder().decode(Book.self, from: data.dropFirst(4)), book.about == about else { return [:] }
        return book.entries
    }

    /// Without those whose field is gone.
    func save() {
        guard isChanged, !isReadOnly, let all = entries else { return }
        let here = all.filter { name, _ in
            // A forecast's fields are in a folder of their own.
            let parts = name.split(separator: "/").map(String.init), layer = file.deletingLastPathComponent()
            let folder = parts[0] == layer.lastPathComponent ? layer : layer.appending(path: "forecast/" + parts[0])
            return Self.stamp(folder.appending(path: parts[1])) != [nil, nil]
        }
        (entries, isChanged) = (here, false)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard !here.isEmpty, let data = try? encoder.encode(Book(about: about, entries: here)) else { return }
        try? (Self.checksum(data) + data).write(to: file, options: .atomic)
    }

    private static func checksum(_ data: Data) -> Data {
        withUnsafeBytes(of: data.withUnsafeBytes { salt_checksum($0.baseAddress, $0.count) }.littleEndian) { Data($0) }
    }
}
