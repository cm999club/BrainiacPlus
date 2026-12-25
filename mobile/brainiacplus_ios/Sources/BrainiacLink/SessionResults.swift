import Foundation

// I risultati della sessione che il telefono mostra: progetti e chat. La
// forma è la fixture `session_projects_list.json` / `session_chats_list.json`,
// che leggono anche i test Dart (`lib/features/phone/projects/`). Un campo
// che manca non rompe l'elenco: si scarta solo ciò che non ha identità.

/// Un progetto del computer come lo mostra l'elenco.
public struct PhoneProjectItem: Hashable, Sendable {
    public let path: String
    public let name: String
    public let kind: String
    public let description: String?
    /// Il progetto ha un logo sul PC: la miniatura si chiede con project.logo.
    public let hasLogo: Bool
    /// Cosa si sta creando (`reel`, `phone-app`…), fra le voci della galleria.
    public let outcome: String?

    public init(
        path: String, name: String, kind: String, description: String?,
        hasLogo: Bool = false, outcome: String? = nil
    ) {
        self.path = path
        self.name = name
        self.kind = kind
        self.description = description
        self.hasLogo = hasLogo
        self.outcome = outcome
    }

    /// Senza percorso non è un progetto: nil. Senza nome, il nome è l'ultima
    /// parte del percorso, come nell'app Flutter.
    public static func parse(_ raw: LinkJSON?) -> PhoneProjectItem? {
        guard case .object? = raw else { return nil }
        let path = raw?["path"]?.string ?? ""
        guard !path.isEmpty else { return nil }
        let name = raw?["name"]?.string ?? String(path.split(separator: "/").last ?? "")
        return PhoneProjectItem(
            path: path,
            name: name,
            kind: raw?["kind"]?.string ?? "",
            description: raw?["description"]?.string,
            hasLogo: raw?["logo"]?.bool == true,
            outcome: raw?["outcome"]?.string
        )
    }
}

/// Una chat del computer nell'elenco.
public struct PhoneChatItem: Equatable, Sendable {
    public let id: String
    public let title: String
    public let updatedAt: Date?
    /// La prima riga non vuota dell'ultimo messaggio; nil se la chat è vuota.
    public let preview: String?
    /// La chat sta rispondendo adesso (solo quella che il PC mostra).
    public let running: Bool

    public init(
        id: String,
        title: String,
        updatedAt: Date?,
        preview: String? = nil,
        running: Bool = false
    ) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.preview = preview
        self.running = running
    }

    /// Senza id non si può aprire: nil. Una data che non si legge è nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneChatItem? {
        guard case .object? = raw else { return nil }
        let id = raw?["id"]?.string ?? ""
        guard !id.isEmpty else { return nil }
        let preview = raw?["preview"]?.string
        return PhoneChatItem(
            id: id,
            title: raw?["title"]?.string ?? "Chat",
            updatedAt: raw?["updatedAt"]?.string.flatMap(parseISODate),
            preview: (preview?.isEmpty ?? true) ? nil : preview,
            running: raw?["running"]?.bool == true
        )
    }

    /// ISO 8601 con i millisecondi, come scrive il computer.
    static func parseISODate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

/// Il risultato di `projects.list` e `chats.list`, letto come elenco.
public enum SessionResults {
    public static func projects(from result: LinkJSON) -> [PhoneProjectItem] {
        (result["projects"]?.array ?? []).compactMap(PhoneProjectItem.parse)
    }

    public static func chats(from result: LinkJSON) -> [PhoneChatItem] {
        (result["sessions"]?.array ?? []).compactMap(PhoneChatItem.parse)
    }
}

/// Una sezione di una lettura della macchina: titolo e righe.
public struct PhoneMachineSection: Equatable, Sendable {
    public let title: String
    public let lines: [String]

    public init(title: String, lines: [String]) {
        self.title = title
        self.lines = lines
    }
}

/// Una parte della macchina del PC (`machine.get`), in sola lettura.
public struct PhoneMachineReading: Equatable, Sendable {
    public let part: String
    public let title: String
    public let sections: [PhoneMachineSection]

    public init(part: String, title: String, sections: [PhoneMachineSection]) {
        self.part = part
        self.title = title
        self.sections = sections
    }

    /// Senza nome di parte non c'è lettura: nil. Il titolo, se manca, è il nome.
    public static func parse(_ raw: LinkJSON?) -> PhoneMachineReading? {
        guard case .object? = raw else { return nil }
        let part = raw?["part"]?.string ?? ""
        guard !part.isEmpty else { return nil }
        let sections = (raw?["sections"]?.array ?? []).compactMap { section -> PhoneMachineSection? in
            guard case .object = section else { return nil }
            let lines = (section["lines"]?.array ?? []).compactMap { $0.string }
            return PhoneMachineSection(title: section["title"]?.string ?? "", lines: lines)
        }
        return PhoneMachineReading(
            part: part,
            title: raw?["title"]?.string ?? part,
            sections: sections
        )
    }
}

/// Un file recente dell'Hub del progetto: percorso relativo, mai assoluto.
public struct PhoneRecentFile: Equatable, Sendable {
    public let path: String
    public let name: String
    public let type: String
    public let size: Int?
    public let modifiedAt: Date?

    public init(path: String, name: String, type: String, size: Int?, modifiedAt: Date?) {
        self.path = path
        self.name = name
        self.type = type
        self.size = size
        self.modifiedAt = modifiedAt
    }

    /// Senza percorso non si apre: nil. Il nome, se manca, è l'ultima parte.
    public static func parse(_ raw: LinkJSON?) -> PhoneRecentFile? {
        guard case .object? = raw else { return nil }
        let path = raw?["path"]?.string ?? ""
        guard !path.isEmpty else { return nil }
        return PhoneRecentFile(
            path: path,
            name: raw?["name"]?.string ?? String(path.split(separator: "/").last ?? ""),
            type: raw?["type"]?.string ?? "",
            size: raw?["size"]?.int,
            modifiedAt: raw?["modifiedAt"]?.string.flatMap(PhoneChatItem.parseISODate)
        )
    }
}

/// La risposta di `project.overview`: l'Hub del progetto in sola lettura.
/// Un campo che manca non rompe l'Hub, come su Android.
public struct PhoneProjectOverview: Equatable, Sendable {
    public struct Folder: Equatable, Sendable {
        public let name: String
        public let files: Int
    }

    public let name: String
    public let kind: String
    public let description: String?
    /// I nomi delle app creative collegate.
    public let apps: [String]
    public let folders: [Folder]
    public let recent: [PhoneRecentFile]
    public let skills: Int
    /// I file cambiati e non salvati in git; nil senza git.
    public let gitChanges: Int?
    /// Da questo telefono l'agente lavora (`canRunAgent` sul computer).
    public let canRunAgent: Bool

    public static func parse(_ raw: LinkJSON?) -> PhoneProjectOverview? {
        guard case .object? = raw else { return nil }
        let folders = (raw?["folders"]?.array ?? []).compactMap { item -> Folder? in
            guard let name = item["name"]?.string, !name.isEmpty else { return nil }
            return Folder(name: name, files: item["files"]?.int ?? 0)
        }
        return PhoneProjectOverview(
            name: raw?["name"]?.string ?? "",
            kind: raw?["kind"]?.string ?? "",
            description: raw?["description"]?.string,
            apps: (raw?["craftApps"]?.array ?? []).compactMap { $0["name"]?.string },
            folders: folders,
            recent: (raw?["recent"]?.array ?? []).compactMap(PhoneRecentFile.parse),
            skills: raw?["skills"]?.int ?? 0,
            gitChanges: raw?["git"]?["changes"]?.int,
            canRunAgent: raw?["canRunAgent"]?.bool == true
        )
    }
}

public extension SessionResults {
    static func overview(from result: LinkJSON) -> PhoneProjectOverview? {
        PhoneProjectOverview.parse(result)
    }
}
