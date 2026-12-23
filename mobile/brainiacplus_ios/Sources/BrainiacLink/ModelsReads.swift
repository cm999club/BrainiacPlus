import Foundation

// I modelli AI del computer visti da qui (`models.get`) e le azioni che si
// possono chiedere (`models.*`, `engine.*`). Solo Foundation, così si prova
// con `swift test` su Linux contro la fixture del desktop.

/// Un modello che un motore può caricare (il menu di Qwen e di DS4).
public struct PhoneEngineModelItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let line: String
    /// Quello che partirà alla prossima accensione.
    public let chosen: Bool
    /// Quello in memoria adesso.
    public let loaded: Bool

    static func parse(_ raw: LinkJSON) -> PhoneEngineModelItem? {
        guard let id = raw["id"]?.string, !id.isEmpty else { return nil }
        return PhoneEngineModelItem(
            id: id,
            title: raw["title"]?.string ?? id,
            line: raw["line"]?.string ?? "",
            chosen: raw["chosen"]?.bool ?? false,
            loaded: raw["loaded"]?.bool ?? false
        )
    }
}

/// Un motore AI del computer: Qwen, DS4, Ollama, Personalizzato.
public struct PhoneModelEngine: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let up: Bool
    /// È il motore con cui risponde il Core.
    public let inUse: Bool
    /// Si accende e si spegne anche da qui.
    public let canControl: Bool
    /// Cosa sta facendo («si accende…»), se sta facendo qualcosa.
    public let activity: String?
    public let model: String?
    public let models: [PhoneEngineModelItem]

    static func parse(_ raw: LinkJSON) -> PhoneModelEngine? {
        guard let id = raw["id"]?.string, !id.isEmpty else { return nil }
        return PhoneModelEngine(
            id: id,
            name: raw["name"]?.string ?? id,
            up: raw["up"]?.bool ?? false,
            inUse: raw["inUse"]?.bool ?? false,
            canControl: raw["canControl"]?.bool ?? false,
            activity: raw["activity"]?.string,
            model: raw["model"]?.string,
            models: (raw["models"]?.array ?? []).compactMap(PhoneEngineModelItem.parse)
        )
    }
}

/// Un modello installato in Ollama sul computer.
public struct PhoneInstalledModel: Equatable, Sendable, Identifiable {
    public let name: String
    public let bytes: Int?
    public let parameters: String?
    public let quantization: String?
    public let context: Int?
    public let tools: Bool
    public let thinks: Bool
    public let images: Bool
    public let loaded: Bool
    public let loadedBytes: Int?
    /// A cosa serve adesso («Riserva»…): finché ne ha uno non si elimina.
    public let roles: [String]
    public let canLoad: Bool
    public let canDelete: Bool
    /// Cosa sta succedendo a questo modello («elimino»…).
    public let busy: String?

    public var id: String { name }

    static func parse(_ raw: LinkJSON) -> PhoneInstalledModel? {
        guard let name = raw["name"]?.string, !name.isEmpty else { return nil }
        return PhoneInstalledModel(
            name: name,
            bytes: raw["bytes"]?.int,
            parameters: raw["parameters"]?.string,
            quantization: raw["quantization"]?.string,
            context: raw["context"]?.int,
            tools: raw["tools"]?.bool ?? false,
            thinks: raw["thinks"]?.bool ?? false,
            images: raw["images"]?.bool ?? false,
            loaded: raw["loaded"]?.bool ?? false,
            loadedBytes: raw["loadedBytes"]?.int,
            roles: (raw["roles"]?.array ?? []).compactMap(\.string),
            canLoad: raw["canLoad"]?.bool ?? false,
            canDelete: raw["canDelete"]?.bool ?? false,
            busy: raw["busy"]?.string
        )
    }
}

/// Lo scaricamento in corso sul computer: uno alla volta.
public struct PhoneModelDownload: Equatable, Sendable {
    public let model: String
    public let done: Int
    public let total: Int?
    public let line: String
    public let canCancel: Bool

    /// Da 0 a 1, o nil se il totale non si sa ancora.
    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(max(Double(done) / Double(total), 0), 1)
    }

    static func parse(_ raw: LinkJSON) -> PhoneModelDownload? {
        guard let model = raw["model"]?.string else { return nil }
        return PhoneModelDownload(
            model: model,
            done: raw["done"]?.int ?? 0,
            total: raw["total"]?.int,
            line: raw["line"]?.string ?? "",
            canCancel: raw["canCancel"]?.bool ?? false
        )
    }
}

/// Un modello consigliato per la macchina del computer.
public struct PhoneModelSuggestion: Equatable, Sendable, Identifiable {
    public let name: String
    public let title: String
    public let note: String
    public let rating: String
    public let bytes: Int?
    public let installed: Bool

    public var id: String { name }

    static func parse(_ raw: LinkJSON) -> PhoneModelSuggestion? {
        guard let name = raw["name"]?.string, !name.isEmpty else { return nil }
        return PhoneModelSuggestion(
            name: name,
            title: raw["title"]?.string ?? name,
            note: raw["note"]?.string ?? "",
            rating: raw["rating"]?.string ?? "",
            bytes: raw["bytes"]?.int,
            installed: raw["installed"]?.bool ?? false
        )
    }
}

/// Com'è finita l'ultima azione chiesta da un telefono o da un tablet. Il
/// computer risponde subito «ho capito» e l'esito arriva qui.
public struct PhoneModelOutcome: Equatable, Sendable {
    public let id: Int
    public let ok: Bool
    public let text: String

    static func parse(_ raw: LinkJSON) -> PhoneModelOutcome? {
        guard let id = raw["id"]?.int else { return nil }
        return PhoneModelOutcome(id: id, ok: raw["ok"]?.bool ?? false, text: raw["text"]?.string ?? "")
    }
}

/// La risposta di `models.get`.
public struct PhoneModelsState: Equatable, Sendable {
    /// Il permesso «Può far lavorare l'agente» di questo dispositivo: senza,
    /// si guarda soltanto.
    public let canManage: Bool
    public let engines: [PhoneModelEngine]
    public let ollamaUp: Bool
    /// L'elenco dei modelli è arrivato. Falso non vuol dire «nessun modello».
    public let ollamaRead: Bool
    /// Perché adesso Ollama non può caricare un modello.
    public let ollamaBlocked: String?
    public let models: [PhoneInstalledModel]
    public let download: PhoneModelDownload?
    public let last: PhoneModelOutcome?
    public let suggestions: [PhoneModelSuggestion]
    public let diskFree: Int?
    public let gpuUsed: Int?
    public let gpuTotal: Int?

    public static func parse(_ result: LinkJSON) -> PhoneModelsState {
        let ollama = result["ollama"]
        return PhoneModelsState(
            canManage: result["canManage"]?.bool ?? false,
            engines: (result["engines"]?.array ?? []).compactMap(PhoneModelEngine.parse),
            ollamaUp: ollama?["up"]?.bool ?? false,
            ollamaRead: ollama?["read"]?.bool ?? false,
            ollamaBlocked: ollama?["blocked"]?.string,
            models: (ollama?["models"]?.array ?? []).compactMap(PhoneInstalledModel.parse),
            download: result["download"].flatMap(PhoneModelDownload.parse),
            last: result["last"].flatMap(PhoneModelOutcome.parse),
            suggestions: (result["suggestions"]?.array ?? []).compactMap(PhoneModelSuggestion.parse),
            diskFree: result["diskFree"]?.int,
            gpuUsed: result["gpu"]?["used"]?.int,
            gpuTotal: result["gpu"]?["total"]?.int
        )
    }

    /// I consigliati che sul computer non ci sono ancora.
    public var toDownload: [PhoneModelSuggestion] { suggestions.filter { !$0.installed } }

    /// Qualcosa sta cambiando: si rilegge più spesso.
    public var isMoving: Bool {
        download != nil || engines.contains { $0.activity != nil } || models.contains { $0.busy != nil }
    }

    /// Ha senso proporre «riserva» solo se il motore principale non è già
    /// Ollama (il computer la rifiuterebbe).
    public var canUseAsReserve: Bool { engines.first(where: \.inUse).map { $0.id != "ollama" } ?? false }
}

/// A cosa si può destinare un modello di Ollama.
public enum PhoneModelRole: String, CaseIterable, Sendable {
    case chat, reserve, images
}

/// Una richiesta della persona sui modelli del computer.
public enum PhoneModelAction: Equatable, Sendable {
    case download(String)
    case cancelDownload(String)
    case load(String)
    case unload(String)
    case delete(String)
    case use(String, PhoneModelRole)
    case startEngine(String)
    case stopEngine(String)
    case chooseModel(engine: String, model: String)
    case useEngine(String)

    public var method: String {
        switch self {
        case .download: return "models.download"
        case .cancelDownload: return "models.cancelDownload"
        case .load: return "models.load"
        case .unload: return "models.unload"
        case .delete: return "models.delete"
        case .use: return "models.use"
        case .startEngine: return "engine.start"
        case .stopEngine: return "engine.stop"
        case .chooseModel: return "engine.model"
        case .useEngine: return "engine.use"
        }
    }

    /// `force` solo dopo che la persona ha letto cosa si interrompe e ha
    /// confermato: il computer rifiuta col codice `working` finché manca.
    public func params(force: Bool = false) -> [String: LinkJSON] {
        var params: [String: LinkJSON]
        switch self {
        case .download(let name), .cancelDownload(let name), .load(let name),
             .unload(let name), .delete(let name):
            params = ["model": .string(name)]
        case .use(let name, let role):
            params = ["model": .string(name), "role": .string(role.rawValue)]
        case .startEngine(let id), .stopEngine(let id), .useEngine(let id):
            params = ["engine": .string(id)]
        case .chooseModel(let engine, let model):
            params = ["engine": .string(engine), "model": .string(model)]
        }
        if force { params["force"] = .bool(true) }
        return params
    }
}

/// Cosa ha risposto il computer a una [PhoneModelAction].
public enum PhoneModelAnswer: Equatable, Sendable {
    /// Presa in carico: l'esito arriva in `last`.
    case accepted
    /// Interromperebbe del lavoro: si chiede alla persona, poi `force`.
    case needsConfirm(String)
    case refused(String)

    public static func from(_ error: SessionError) -> PhoneModelAnswer {
        error.code == "working" ? .needsConfirm(error.reason) : .refused(error.reason)
    }
}

/// Le frasi della sezione «Modelli».
public enum ModelsCopy {
    public static let readOnly =
        "Da questo \(ThisDevice.name) i modelli si guardano soltanto: per gestirli, accendi «Può far lavorare l'agente» nel pannello Telefoni del computer."
    public static let ollamaOff = "Ollama è spento sul computer. Si accende da lì, in Impostazioni → Motore."
    public static let ollamaUnread = "Ollama è acceso ma non ha ancora mandato l'elenco dei modelli."
    public static let noModels = "Nessun modello installato: scaricane uno qui sotto."
    public static let oldComputer =
        "Il computer non sa ancora gestire i modelli da qui: aggiorna BrainiacPlus sul computer."
    public static let downloadHint = "Il nome com'è nella libreria di Ollama, per esempio qwen3:8b. Lo scarica il computer, non questo \(ThisDevice.name)."

    public static func deleteMessage(_ model: PhoneInstalledModel) -> String {
        let freed = model.bytes.map { " Libera \(size($0)) sul disco." } ?? ""
        return "\(model.name) si toglie dal computer.\(freed) Per riaverlo va scaricato di nuovo."
    }

    /// «24,2 GB», «512 MB», con le stesse unità della scheda Motore.
    public static func size(_ bytes: Int) -> String {
        let gib = Double(bytes) / 1_073_741_824
        if gib >= 1 { return "\(decimal(gib)) GB" }
        return "\(Int((Double(bytes) / 1_048_576).rounded())) MB"
    }

    /// Una cifra dopo la virgola, all'italiana, senza dipendere dalla lingua
    /// del dispositivo.
    private static func decimal(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        return "\(tenths / 10),\(tenths % 10)"
    }

    /// «5,0 GB · 8.2B · Q4_K_M · 40k di contesto».
    public static func details(_ model: PhoneInstalledModel) -> String {
        var parts: [String] = []
        if let bytes = model.bytes { parts.append(size(bytes)) }
        if let parameters = model.parameters { parts.append(parameters) }
        if let quantization = model.quantization { parts.append(quantization) }
        if let context = model.context, context >= 1024 { parts.append("\(context / 1024)k di contesto") }
        return parts.joined(separator: " · ")
    }

    /// Cosa sa fare: strumenti, ragionamento, immagini.
    public static func abilities(_ model: PhoneInstalledModel) -> [String] {
        [("strumenti", model.tools), ("ragiona", model.thinks), ("vede le immagini", model.images)]
            .filter(\.1).map(\.0)
    }

    public static func engineLine(_ engine: PhoneModelEngine) -> String {
        if let activity = engine.activity { return activity }
        let state = engine.up ? "Acceso" : "Spento"
        guard let model = engine.model, !model.isEmpty else { return state }
        return "\(state) · \(model)"
    }

    /// «Scheda grafica 24,2 di 31,9 GB · disco libero 100,0 GB».
    public static func machine(_ state: PhoneModelsState) -> String? {
        var parts: [String] = []
        if let used = state.gpuUsed, let total = state.gpuTotal {
            parts.append("Scheda grafica: \(size(used)) usati su \(size(total))")
        }
        if let free = state.diskFree { parts.append("Disco libero: \(size(free))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public static func role(_ role: PhoneModelRole) -> String {
        switch role {
        case .chat: return "Modello di Ollama per la chat"
        case .reserve: return "Riserva se il motore si ferma"
        case .images: return "Lettura delle immagini"
        }
    }
}
