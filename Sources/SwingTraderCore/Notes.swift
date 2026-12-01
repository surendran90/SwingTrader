import Foundation

/// A free-form idea the user jots down.
public struct IdeaNote: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var created: Date

    public init(id: UUID = UUID(), text: String, created: Date = Date()) {
        self.id = id; self.text = text; self.created = created
    }
}

/// Reads and writes notes in their own file, separate from trades.
public enum NotesFile {
    public static func load(from url: URL) -> [IdeaNote] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let notes = try? dec.decode([IdeaNote].self, from: data) { return notes }
        // Unreadable: move it aside so the next save can't overwrite it.
        let stamp = Int(Date().timeIntervalSince1970)
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json"))
        return []
    }

    public static func save(_ notes: [IdeaNote], to url: URL) throws {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(notes).write(to: url, options: .atomic)
    }
}
