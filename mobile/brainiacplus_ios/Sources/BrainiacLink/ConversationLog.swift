import Foundation

/// La conversazione come l'ha vista il telefono, dalla più vecchia.
///
/// Limitata: tiene al più `cap` righe e butta le più vecchie. Un registro
/// illimitato su un telefono lasciato in ascolto per ore sarebbe una perdita
/// di memoria travestita da cronologia.
public struct ConversationLog: Equatable, Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public enum Speaker: Equatable, Sendable {
            /// Quello che il computer ha capito di te.
            case heard
            /// Quello che il computer risponde.
            case reply
        }

        public let id: Int
        public let speaker: Speaker
        public let text: String
    }

    public let cap: Int
    public private(set) var entries: [Entry] = []
    private var nextID = 0

    public init(cap: Int = 50) {
        self.cap = max(1, cap)
    }

    public var isEmpty: Bool { entries.isEmpty }

    public mutating func heard(_ text: String) { append(.heard, text) }
    public mutating func reply(_ text: String) { append(.reply, text) }

    public mutating func clear() { entries.removeAll() }

    private mutating func append(_ speaker: Entry.Speaker, _ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        entries.append(Entry(id: nextID, speaker: speaker, text: trimmed))
        nextID += 1
        if entries.count > cap {
            entries.removeFirst(entries.count - cap)
        }
    }
}
