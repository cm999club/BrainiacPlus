import Foundation

/// Un progetto che vive dentro l'iPad: una cartella, e i comandi diretti per
/// lavorarci. Sono codice dell'app, perché iPadOS non lascia avviare altri
/// programmi. Ogni percorso è relativo alla cartella e non ne esce mai,
/// nemmeno attraverso un collegamento.
public struct TabletWorkspace: Sendable {
    public struct Item: Equatable, Sendable {
        public let path: String
        public let isFolder: Bool
        public let bytes: Int
    }

    public struct Hit: Equatable, Sendable {
        public let path: String
        public let line: Int
        public let text: String
    }

    public enum Failure: LocalizedError, Equatable {
        case outside(String)
        case missing(String)
        case notText(String)
        case tooBig(String)
        /// Il testo da cambiare non c'è, o c'è più di una volta.
        case notOnce(String, found: Int)
        case taken(String)

        public var errorDescription: String? {
            switch self {
            case .outside(let path): return "«\(path)» è fuori dal progetto."
            case .missing(let path): return "«\(path)» non c'è."
            case .notText(let path): return "«\(path)» non è un file di testo."
            case .tooBig(let path): return "«\(path)» è troppo grande da leggere qui."
            case .notOnce(_, found: 0): return "Il testo da cambiare non c'è nel file: rileggilo e copialo com'è."
            case .notOnce(_, let found):
                return "Il testo da cambiare c'è \(found) volte: aggiungi qualche riga intorno per dire quale."
            case .taken(let path): return "«\(path)» c'è già."
            }
        }
    }

    /// Il file più grande che si legge come testo.
    public static let biggestText = 2_000_000
    /// Le righe di una lettura e i risultati di una ricerca: la memoria del
    /// modello è corta.
    public static let lines = 200
    public static let hits = 40
    /// Una riga più lunga si taglia.
    static let longestLine = 400

    public let root: URL

    public init(root: URL) { self.root = root.standardizedFileURL.resolvingSymlinksInPath() }

    // MARK: - Leggere

    /// Cosa c'è in una cartella; i nomi col punto davanti non si vedono.
    public func list(_ folder: String = "") throws -> [Item] {
        let url = try locate(folder)
        guard isFolder(url) else { throw Failure.missing(folder) }
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.compactMap { name in
            let inside = url.appendingPathComponent(name)
            guard !isLink(inside) else { return nil }
            let folder = isFolder(inside)
            return Item(path: relative(inside), isFolder: folder, bytes: folder ? 0 : size(inside))
        }
    }

    /// Le righe di un file, da [first] (la prima è 1), e quante sono in tutto.
    public func read(_ path: String, from first: Int = 1) throws -> (text: String, first: Int, total: Int) {
        let all = try text(path).components(separatedBy: "\n")
        let start = min(max(1, first), all.count)
        let part = all[(start - 1)..<min(all.count, start - 1 + Self.lines)]
        return (part.joined(separator: "\n"), start, all.count)
    }

    /// Dove compare un testo, senza badare alle maiuscole.
    public func search(_ wanted: String, in folder: String = "") throws -> [Hit] {
        guard !wanted.isEmpty else { return [] }
        var found: [Hit] = []
        var waiting = [folder]
        while let next = waiting.popLast() {
            for item in try list(next).reversed() where item.isFolder { waiting.append(item.path) }
            for item in try list(next) where !item.isFolder {
                guard let text = try? text(item.path) else { continue }
                for (index, line) in text.components(separatedBy: "\n").enumerated()
                where line.range(of: wanted, options: .caseInsensitive) != nil {
                    let shown = line.trimmingCharacters(in: .whitespaces).prefix(Self.longestLine)
                    found.append(Hit(path: item.path, line: index + 1, text: String(shown)))
                    if found.count == Self.hits { return found }
                }
            }
        }
        return found
    }

    // MARK: - Scrivere

    /// Scrive un file intero, con le cartelle che gli servono.
    public func write(_ path: String, _ text: String) throws {
        let url = try locate(path, writing: true)
        guard !isFolder(url) else { throw Failure.taken(path) }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    /// Cambia un pezzo di un file, che deve esserci una volta sola.
    public func replace(_ path: String, _ old: String, with new: String) throws {
        let before = try text(path)
        let pieces = old.isEmpty ? [before] : before.components(separatedBy: old)
        guard pieces.count == 2 else { throw Failure.notOnce(path, found: pieces.count - 1) }
        try write(path, pieces.joined(separator: new))
    }

    /// Sposta o rinomina, mai sopra qualcosa che c'è già.
    public func move(_ path: String, to target: String) throws {
        let from = try locate(path, writing: true)
        guard FileManager.default.fileExists(atPath: from.path) else { throw Failure.missing(path) }
        let destination = try locate(target, writing: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.taken(target) }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: from, to: destination)
    }

    // MARK: - Percorsi

    /// Il posto vero di un percorso del progetto. Un collegamento sulla via
    /// si rifiuta, anche se porta ancora dentro.
    private func locate(_ path: String, writing: Bool = false) throws -> URL {
        let clean = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        guard !clean.hasPrefix("/"), !clean.hasPrefix("~"), !clean.contains("\0") else { throw Failure.outside(path) }
        let parts = clean.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.contains("..") else { throw Failure.outside(path) }
        guard !writing || !parts.isEmpty else { throw Failure.outside(path) }
        // I file di servizio, come `.git`, non sono dell'agente.
        guard !parts.contains(where: { $0.hasPrefix(".") }) else { throw Failure.outside(path) }
        var url = root
        for part in parts {
            url.appendPathComponent(part)
            guard !isLink(url) else { throw Failure.outside(path) }
        }
        return url
    }

    private func relative(_ url: URL) -> String {
        String(url.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func text(_ path: String) throws -> String {
        let url = try locate(path)
        guard FileManager.default.fileExists(atPath: url.path), !isFolder(url) else { throw Failure.missing(path) }
        guard size(url) <= Self.biggestText else { throw Failure.tooBig(path) }
        let data = try Data(contentsOf: url)
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw Failure.notText(path) }
        return text
    }

    private func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    private func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }
}
