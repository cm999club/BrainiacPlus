import Foundation

// Le letture delle sottopagine: la macchina coi grafici, le attività
// pianificate, i file e i lavori di un progetto. Le stesse che il telefono
// Android fa in `lib/features/phone/`; le forme sono le fixture
// `session_machine_get`, `session_automations_list`, `session_project_files`,
// `session_project_file`, `session_threads_list` e `session_threads_get`.

// MARK: - La macchina

/// Le parti della macchina, coi nomi che il computer accetta.
public enum PhoneMachinePart: String, CaseIterable, Hashable, Sendable, Identifiable {
    case cpu, memory, gpu, disk

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpu: return "Processore"
        case .memory: return "Memoria"
        case .gpu: return "Scheda grafica"
        case .disk: return "Disco"
        }
    }
}

/// I numeri di una parte della macchina: barre, dati in riga, andamento.
public struct PhoneMachineFigures: Equatable, Sendable {
    public struct Gauge: Equatable, Sendable {
        public let label: String
        /// Da 0 a 100.
        public let percent: Double
        public let text: String
    }

    public struct Fact: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    public struct Series: Equatable, Sendable {
        public let label: String
        public let unit: String
        public let values: [Double]
    }

    public let gauges: [Gauge]
    public let facts: [Fact]
    public let series: [Series]

    /// Un computer di prima non manda i numeri: nil, e restano le righe.
    public static func parse(_ raw: LinkJSON?) -> PhoneMachineFigures? {
        guard case .object? = raw else { return nil }
        return PhoneMachineFigures(
            gauges: (raw?["gauges"]?.array ?? []).compactMap { gauge in
                guard case .number(let percent)? = gauge["percent"] else { return nil }
                return Gauge(
                    label: gauge["label"]?.string ?? "",
                    percent: min(100, max(0, percent)),
                    text: gauge["text"]?.string ?? ""
                )
            },
            facts: (raw?["facts"]?.array ?? []).compactMap { fact in
                guard let value = fact["value"]?.string, !value.isEmpty else { return nil }
                return Fact(label: fact["label"]?.string ?? "", value: value)
            },
            series: (raw?["series"]?.array ?? []).compactMap { series in
                let values = (series["values"]?.array ?? []).compactMap { value -> Double? in
                    if case .number(let number) = value { return number }
                    return nil
                }
                // Un punto solo non è un andamento.
                guard values.count > 1 else { return nil }
                return Series(
                    label: series["label"]?.string ?? "", unit: series["unit"]?.string ?? "", values: values)
            }
        )
    }
}

// MARK: - Attività pianificate

/// Un'attività pianificata del computer.
public struct PhoneAutomationItem: Equatable, Sendable, Identifiable {
    /// Com'è messa, con le parole della pagina Automazioni del computer.
    public enum Standing: Equatable, Sendable {
        case active, paused, unconfirmed, byHand, toFix, stopped

        public var word: String {
            switch self {
            case .active: return "Attiva"
            case .paused: return "In pausa"
            case .unconfirmed: return "Da confermare"
            case .byHand: return "Solo a mano"
            case .toFix: return "Da sistemare"
            case .stopped: return "Ferma"
            }
        }
    }

    public let id: String
    public let name: String
    public let description: String
    public let active: Bool
    public let status: String
    public let blocked: String?
    /// «ogni giorno alle 08:00»; nil da un computer di prima.
    public let when: String?
    public let nextRun: Date?
    public let lastRun: Date?
    public let runs: Int
    public let failures: Int

    public var standing: Standing {
        if !active || status == "paused" { return .paused }
        switch blocked {
        case nil: return .active
        case "unconfirmed"?: return .unconfirmed
        case "manualOnly"?: return .byHand
        case "noInstruction"?, "invalidSchedule"?: return .toFix
        // Un motivo che questa versione non conosce: non parte, e basta.
        default: return .stopped
        }
    }

    /// Sta girando adesso.
    public var isRunning: Bool { active && status == "running" }

    /// L'ultima volta non è riuscita.
    public var lastFailed: Bool { active && status == "failed" }

    /// Senza id non è un'attività: nil.
    public static func parse(_ raw: LinkJSON) -> PhoneAutomationItem? {
        guard let id = raw["id"]?.string, !id.isEmpty else { return nil }
        let when = raw["when"]?.string ?? ""
        return PhoneAutomationItem(
            id: id,
            name: raw["name"]?.string ?? "",
            description: raw["description"]?.string ?? "",
            active: raw["active"]?.bool == true,
            status: raw["status"]?.string ?? "",
            blocked: raw["blocked"]?.string,
            when: when.isEmpty ? nil : when,
            nextRun: raw["nextRun"]?.string.flatMap(PhoneChatItem.parseISODate),
            lastRun: raw["lastRun"]?.string.flatMap(PhoneChatItem.parseISODate),
            runs: raw["executionCount"]?.int ?? 0,
            failures: raw["failureCount"]?.int ?? 0
        )
    }
}

/// Le attività del computer, e cosa può farci questo dispositivo.
public struct PhoneAutomationList: Equatable, Sendable {
    public let automations: [PhoneAutomationItem]
    public let canCreate: Bool
    public let canPause: Bool
    public let canRun: Bool

    public static func parse(_ result: LinkJSON) -> PhoneAutomationList? {
        guard let automations = result["automations"]?.array else { return nil }
        return PhoneAutomationList(
            automations: automations.compactMap(PhoneAutomationItem.parse),
            canCreate: result["canCreate"]?.bool == true,
            canPause: result["canPause"]?.bool == true,
            canRun: result["canRun"]?.bool == true
        )
    }
}

// MARK: - File di un progetto

/// Una voce di una cartella del progetto. Il percorso è relativo, mai
/// assoluto.
public struct PhoneFileEntry: Hashable, Sendable, Identifiable {
    public let path: String
    public let name: String
    public let isFolder: Bool
    /// `image`, `text` o `other`.
    public let type: String
    public let size: Int?
    public let modifiedAt: Date?

    public var id: String { path }

    /// Il computer manda il nome: il percorso è quello della cartella [dir]
    /// più il nome. Senza nome non si apre: nil.
    public static func parse(_ raw: LinkJSON, in dir: String) -> PhoneFileEntry? {
        guard let name = raw["name"]?.string, !name.isEmpty else { return nil }
        return PhoneFileEntry(
            path: dir.isEmpty ? name : "\(dir)/\(name)",
            name: name,
            isFolder: raw["kind"]?.string == "dir",
            type: raw["type"]?.string ?? "other",
            size: raw["size"]?.int,
            modifiedAt: raw["modifiedAt"]?.string.flatMap(PhoneChatItem.parseISODate)
        )
    }
}

/// Una cartella del progetto (`project.files`).
public struct PhoneFolderListing: Equatable, Sendable {
    public let dir: String
    public let entries: [PhoneFileEntry]
    /// Ce n'erano di più di quante il computer ne manda.
    public let truncated: Bool

    public static func parse(_ result: LinkJSON) -> PhoneFolderListing? {
        guard let entries = result["entries"]?.array else { return nil }
        let dir = result["dir"]?.string ?? ""
        return PhoneFolderListing(
            dir: dir,
            entries: entries.compactMap { PhoneFileEntry.parse($0, in: dir) },
            truncated: result["truncated"]?.bool == true
        )
    }
}

/// L'anteprima di un file (`project.file`).
public struct PhoneFilePreview: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// Un'immagine già rimpicciolita dal computer.
        case image(Data)
        /// Un testo; `truncated` se il file continua.
        case text(String, truncated: Bool)
        /// Niente da mostrare, col motivo per la persona.
        case none(String)
    }

    public let path: String
    public let name: String
    public let size: Int?
    public let content: Content

    public static func parse(_ result: LinkJSON) -> PhoneFilePreview? {
        guard let path = result["path"]?.string, !path.isEmpty else { return nil }
        let content: Content
        if let base64 = result["image"]?["base64"]?.string, let data = Data(base64Encoded: base64) {
            content = .image(data)
        } else if let text = result["text"]?.string {
            content = .text(text, truncated: result["truncated"]?.bool == true)
        } else if result["tooLarge"]?.bool == true {
            content = .none("È troppo grande per l'anteprima: aprilo sul computer.")
        } else if result["unreadable"]?.bool == true {
            content = .none("Il computer non riesce a leggerlo.")
        } else {
            content = .none("Questo tipo di file si apre sul computer.")
        }
        return PhoneFilePreview(
            path: path,
            name: result["name"]?.string ?? String(path.split(separator: "/").last ?? ""),
            size: result["size"]?.int,
            content: content
        )
    }
}

// MARK: - Lavori di un progetto

/// Un lavoro che il coordinatore del progetto ha aperto sul computer.
public struct PhoneThreadItem: Hashable, Sendable, Identifiable {
    public enum State: String, Hashable, Sendable {
        case working, blocked, reviewReady, done, failed, stopped

        /// Le parole del pannello del computer.
        public var word: String {
            switch self {
            case .working: return "Lavora"
            case .blocked: return "Serve te"
            case .reviewReady: return "Da rivedere"
            case .done: return "Fatto"
            case .failed: return "Fallito"
            case .stopped: return "Fermato"
            }
        }
    }

    /// Un giro: stato e riassunto mancano se il computer non lo ricorda più.
    public struct Round: Hashable, Sendable, Identifiable {
        public let number: Int
        public let status: String?
        public let summary: String?
        public var id: Int { number }
    }

    public let id: String
    public let title: String
    public let goal: String
    public let state: State
    public let summary: String?
    public let updatedAt: Date?
    public let canMessage: Bool
    public let canAccept: Bool
    public let canStop: Bool
    /// Solo da `threads.get`; nell'elenco è vuoto.
    public let rounds: [Round]

    public static func parse(_ raw: LinkJSON?) -> PhoneThreadItem? {
        guard let raw, let id = raw["id"]?.string, !id.isEmpty else { return nil }
        return PhoneThreadItem(
            id: id,
            title: raw["title"]?.string ?? "",
            goal: raw["goal"]?.string ?? "",
            state: raw["state"]?.string.flatMap(State.init) ?? .stopped,
            summary: raw["summary"]?.string,
            updatedAt: raw["updatedAt"]?.string.flatMap(PhoneChatItem.parseISODate),
            canMessage: raw["canMessage"]?.bool == true,
            canAccept: raw["canAccept"]?.bool == true,
            canStop: raw["canStop"]?.bool == true,
            rounds: (raw["rounds"]?.array ?? []).compactMap { round in
                guard let number = round["number"]?.int else { return nil }
                return Round(number: number, status: round["status"]?.string, summary: round["summary"]?.string)
            }
        )
    }
}

/// I lavori di un progetto, e se da questo dispositivo ci si mette mano.
public struct PhoneThreadList: Equatable, Sendable {
    public let threads: [PhoneThreadItem]
    public let canRunAgent: Bool

    public static func parse(_ result: LinkJSON) -> PhoneThreadList? {
        guard let threads = result["threads"]?.array else { return nil }
        return PhoneThreadList(
            threads: threads.compactMap(PhoneThreadItem.parse),
            canRunAgent: result["canRunAgent"]?.bool == true
        )
    }
}

public extension SessionResults {
    static func figures(from result: LinkJSON) -> PhoneMachineFigures? {
        PhoneMachineFigures.parse(result["figures"])
    }

}
