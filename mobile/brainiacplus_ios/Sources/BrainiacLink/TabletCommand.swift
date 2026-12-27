import Foundation

/// Un comando diretto chiesto dal modello dell'iPad, com'è scritto nella sua
/// chiamata: letto, controllato, eseguito nel progetto.
public enum TabletCommand: Equatable, Sendable {
    case list(folder: String)
    case read(path: String, from: Int)
    case search(text: String, folder: String)
    case write(path: String, text: String)
    case replace(path: String, old: String, new: String)
    case move(path: String, to: String)
    /// Un programmino JavaScript sui testi del progetto ([TabletScript]).
    case script(String)

    /// Quello che il modello legge dopo un comando.
    public struct Outcome: Equatable, Sendable {
        public let text: String
        public let ok: Bool

        public init(text: String, ok: Bool) {
            self.text = text
            self.ok = ok
        }
    }

    /// Scrive, cambia o sposta qualcosa.
    public var changes: Bool {
        switch self {
        case .list, .read, .search: return false
        case .write, .replace, .move, .script: return true
        }
    }

    /// La riga che la persona vede mentre succede.
    public var label: String {
        switch self {
        case .list(let folder): return folder.isEmpty ? "Guardo i file del progetto" : "Guardo in \(folder)"
        case .read(let path, _): return "Leggo \(path)"
        case .search(let text, _): return "Cerco «\(text)»"
        case .write(let path, _): return "Scrivo \(path)"
        case .replace(let path, _, _): return "Cambio \(path)"
        case .move(let path, let target): return "Sposto \(path) in \(target)"
        case .script: return "Eseguo un programmino sui file"
        }
    }

    // MARK: - La chiamata

    /// Nil se il comando non c'è o manca qualcosa: allora si dice al modello
    /// con [misread].
    public init?(name: String, arguments: LinkJSON) {
        func word(_ key: String) -> String? { arguments[key]?.string }
        switch name {
        case "list_files":
            self = .list(folder: word("folder") ?? "")
        case "read_file":
            guard let path = word("path") else { return nil }
            var line = 1
            if case .number(let number)? = arguments["from_line"], number >= 1, number < 1e9 { line = Int(number) }
            self = .read(path: path, from: line)
        case "search":
            guard let text = word("text"), !text.isEmpty else { return nil }
            self = .search(text: text, folder: word("folder") ?? "")
        case "write_file":
            guard let path = word("path"), let text = word("text") else { return nil }
            self = .write(path: path, text: text)
        case "replace_text":
            guard let path = word("path"), let old = word("old"), let new = word("new") else { return nil }
            self = .replace(path: path, old: old, new: new)
        case "move_file":
            guard let path = word("path"), let target = word("to") else { return nil }
            self = .move(path: path, to: target)
        case "run_script":
            guard let code = word("code"), !code.isEmpty else { return nil }
            self = .script(code)
        default:
            return nil
        }
    }

    public static func misread(_ name: String) -> Outcome {
        Outcome(
            text: names.contains(name)
                ? "A «\(name)» manca un argomento: rileggi com'è fatto."
                : "«\(name)» non esiste. Ci sono solo: \(names.joined(separator: ", ")).",
            ok: false)
    }

    private static let names = [
        "list_files", "read_file", "search", "write_file", "replace_text", "move_file", "run_script",
    ]

    // MARK: - Eseguire

    public func run(in space: TabletWorkspace) -> Outcome {
        do {
            return Outcome(text: try answer(space), ok: true)
        } catch {
            return Outcome(text: error.localizedDescription, ok: false)
        }
    }

    private func answer(_ space: TabletWorkspace) throws -> String {
        switch self {
        case .list(let folder):
            let items = try space.list(folder)
            if items.isEmpty { return "La cartella è vuota." }
            return items.map { $0.isFolder ? "\($0.path)/" : "\($0.path) (\($0.bytes) byte)" }.joined(separator: "\n")
        case .read(let path, let from):
            let part = try space.read(path, from: from)
            let last = part.first + part.text.components(separatedBy: "\n").count - 1
            guard part.first > 1 || last < part.total else { return part.text }
            return "[righe \(part.first)-\(last) di \(part.total)]\n\(part.text)"
        case .search(let text, let folder):
            let hits = try space.search(text, in: folder)
            if hits.isEmpty { return "Nessun risultato." }
            return hits.map { "\($0.path):\($0.line): \($0.text)" }.joined(separator: "\n")
        case .write(let path, let text):
            try space.write(path, text)
            return "Scritto \(path)."
        case .replace(let path, let old, let new):
            try space.replace(path, old, with: new)
            return "Cambiato \(path)."
        case .move(let path, let target):
            try space.move(path, to: target)
            return "Spostato in \(target)."
        case .script:
            throw TabletWorkspace.Failure.missing("JavaScript")
        }
    }

    // MARK: - Per il modello

    /// Gli strumenti come li legge Qwen3 (il suo modello di conversazione li
    /// mette in fondo alle istruzioni). Corti: la conversazione tiene pochi
    /// token.
    public static let prompt = """
        # Tools

        You may call one or more functions to assist with the user query.

        You are provided with function signatures within <tools></tools> XML tags:
        <tools>
        \(signatures.joined(separator: "\n"))
        </tools>

        For each function call, return a json object with function name and arguments within <tool_call></tool_call> XML tags:
        <tool_call>
        {"name": <function-name>, "arguments": <args-json-object>}
        </tool_call>
        """

    static let signatures = [
        signature("list_files", "Elenca i file di una cartella del progetto", ["folder": "vuoto = tutto il progetto"]),
        signature(
            "read_file", "Legge un file di testo, \(TabletWorkspace.lines) righe alla volta",
            ["path": "", "from_line": "numero"], needs: ["path"]),
        signature("search", "Cerca un testo nei file", ["text": "", "folder": ""], needs: ["text"]),
        signature("write_file", "Scrive un file intero", ["path": "", "text": ""], needs: ["path", "text"]),
        signature(
            "replace_text", "Cambia un pezzo di un file; «old» deve esserci una volta sola",
            ["path": "", "old": "", "new": ""], needs: ["path", "old", "new"]),
        signature("move_file", "Sposta o rinomina un file", ["path": "", "to": ""], needs: ["path", "to"]),
        signature(
            "run_script",
            "Esegue JavaScript per contare o cambiare molti testi: files[percorso] è il testo di un file, "
                + "assegnarlo lo riscrive; print() mostra",
            ["code": ""], needs: ["code"]),
    ]

    private static func signature(
        _ name: String, _ description: String, _ arguments: [String: String], needs: [String] = []
    ) -> String {
        let properties = arguments.sorted { $0.key < $1.key }.map { key, note in
            let type = note == "numero" ? "integer" : "string"
            let words = note.isEmpty || note == "numero" ? "" : ", \"description\": \"\(note)\""
            return "\"\(key)\": {\"type\": \"\(type)\"\(words)}"
        }
        let required = needs.map { "\"\($0)\"" }.joined(separator: ", ")
        return "{\"type\": \"function\", \"function\": {\"name\": \"\(name)\", \"description\": \"\(description)\", "
            + "\"parameters\": {\"type\": \"object\", \"properties\": {\(properties.joined(separator: ", "))}, "
            + "\"required\": [\(required)]}}}"
    }

    /// Le risposte ai comandi, come Qwen3 se le aspetta: un messaggio della
    /// persona.
    public static func reply(_ outcomes: [Outcome]) -> String {
        outcomes.map { "<tool_response>\n\($0.text)\n</tool_response>" }.joined(separator: "\n")
    }
}
