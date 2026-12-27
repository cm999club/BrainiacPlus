import Foundation

/// Un progetto che sta dentro l'iPad.
public struct TabletProject: Identifiable, Hashable, Sendable {
    public let name: String
    public let root: URL
    /// L'ultima volta che è cambiato qualcosa.
    public let changedAt: Date

    public var id: String { name }
    public var space: TabletWorkspace { TabletWorkspace(root: root) }
}

/// I progetti dell'iPad: una cartella per ognuno, col suo nome, così nell'app
/// File si riconoscono.
public struct TabletProjects: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case unnamed
        case taken(String)

        public var errorDescription: String? {
            switch self {
            case .unnamed: return "Dagli un nome con almeno una lettera o un numero."
            case .taken(let name): return "Hai già un progetto che si chiama «\(name)»."
            }
        }
    }

    public static let longestName = 60

    public let home: URL

    public init(home: URL) { self.home = home }

    /// Dal più recente.
    public func all() -> [TabletProject] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let inside = try? FileManager.default.contentsOfDirectory(
            at: home, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return (inside ?? []).compactMap { url in
            guard let facts = try? url.resourceValues(forKeys: keys),
                facts.isDirectory == true, facts.isSymbolicLink != true
            else { return nil }
            return TabletProject(
                name: url.lastPathComponent, root: url, changedAt: facts.contentModificationDate ?? .distantPast)
        }
        .sorted { ($1.changedAt, $0.name) < ($0.changedAt, $1.name) }
    }

    /// Crea la cartella; l'idea, se c'è, diventa `brief.md`.
    public func create(_ wanted: String, about: String = "") throws -> TabletProject {
        let root = try place(wanted)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let idea = about.trimmingCharacters(in: .whitespacesAndNewlines)
        if !idea.isEmpty {
            try TabletWorkspace(root: root).write("brief.md", "# \(root.lastPathComponent)\n\n\(idea)\n")
        }
        return TabletProject(name: root.lastPathComponent, root: root, changedAt: Date())
    }

    public func rename(_ project: TabletProject, to wanted: String) throws -> TabletProject {
        guard Self.cleaned(wanted) != project.name else { return project }
        let root = try place(wanted)
        try FileManager.default.moveItem(at: project.root, to: root)
        return TabletProject(name: root.lastPathComponent, root: root, changedAt: project.changedAt)
    }

    public func delete(_ project: TabletProject) throws { try FileManager.default.removeItem(at: project.root) }

    private func place(_ wanted: String) throws -> URL {
        guard let name = Self.cleaned(wanted) else { throw Failure.unnamed }
        // Il disco dell'iPad non distingue le maiuscole.
        if let same = all().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw Failure.taken(same.name)
        }
        return home.appendingPathComponent(name, isDirectory: true)
    }

    /// Il nome com'è scritto, senza quello che una cartella non può avere.
    public static func cleaned(_ wanted: String) -> String? {
        let allowed = wanted.unicodeScalars.map { scalar -> String in
            "/\\:*?\"<>|".unicodeScalars.contains(scalar) || CharacterSet.controlCharacters.contains(scalar)
                ? " " : String(scalar)
        }.joined()
        let words = allowed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let name = String(words.drop { $0 == "." }.prefix(longestName))
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return name.contains(where: { $0.isLetter || $0.isNumber }) ? name : nil
    }
}
