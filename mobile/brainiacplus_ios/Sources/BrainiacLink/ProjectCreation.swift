import Foundation

// Creare un progetto sul computer: la galleria che il computer manda
// (`project.recipes`), le risposte della persona (`project.create`) e
// l'avanzamento (`project.creation`). Come il telefono Android
// (`features/phone/projects/phone_project_gallery.dart`), con una
// differenza: qui l'elenco non è dentro l'app, parole comprese. Solo
// Foundation, così si prova con `swift test` su Linux.

/// Un'opzione di una scelta rapida: «9:16», «30 s», «Divertente».
public struct PhoneOutcomeOption: Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String

    public static func parse(_ raw: LinkJSON) -> PhoneOutcomeOption? {
        guard let id = raw["id"]?.string, !id.isEmpty else { return nil }
        return PhoneOutcomeOption(id: id, label: raw["label"]?.string ?? id)
    }
}

/// Una scelta che si fa con un tocco: il formato, la durata, il tono.
public struct PhoneOutcomeChoice: Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let options: [PhoneOutcomeOption]
    /// L'opzione da cui si parte: c'è sempre.
    public let start: String

    /// Senza opzioni non c'è niente da scegliere: nil.
    public static func parse(_ raw: LinkJSON) -> PhoneOutcomeChoice? {
        guard let id = raw["id"]?.string, !id.isEmpty else { return nil }
        let options = (raw["options"]?.array ?? []).compactMap(PhoneOutcomeOption.parse)
        guard let first = options.first else { return nil }
        let start = raw["start"]?.string
        return PhoneOutcomeChoice(
            id: id,
            label: raw["label"]?.string ?? "",
            options: options,
            start: options.first { $0.id == start }?.id ?? first.id
        )
    }
}

/// Una cosa che si può creare: un reel, un logo, un bot Telegram.
public struct PhoneOutcome: Hashable, Sendable, Identifiable {
    public let id: String
    public let group: String
    public let label: String
    public let blurb: String
    /// Un esempio di cosa scrivere, nel campo vuoto.
    public let hint: String
    /// Le parole che la trovano nella ricerca.
    public let words: [String]
    /// Un progetto fatto di file: niente da costruire.
    public let files: Bool
    /// Per crearla il computer esegue dei comandi: chiede il permesso.
    public let runs: Bool
    public let choices: [PhoneOutcomeChoice]
    /// Le prime cose da chiedere all'assistente, appena il progetto c'è.
    public let requests: [String]

    public static func parse(_ raw: LinkJSON) -> PhoneOutcome? {
        guard let id = raw["id"]?.string, !id.isEmpty else { return nil }
        return PhoneOutcome(
            id: id,
            group: raw["group"]?.string ?? "",
            label: raw["label"]?.string ?? id,
            blurb: raw["blurb"]?.string ?? "",
            hint: raw["hint"]?.string ?? "",
            words: (raw["words"]?.array ?? []).compactMap(\.string),
            files: raw["files"]?.bool == true,
            runs: raw["runs"]?.bool == true,
            choices: (raw["choices"]?.array ?? []).compactMap(PhoneOutcomeChoice.parse),
            requests: (raw["requests"]?.array ?? []).compactMap(\.string)
        )
    }

    /// Il disegno della scheda, fra i simboli di sistema. Una cosa nuova, che
    /// questa versione non conosce, prende la scintilla.
    public var symbol: String { Self.symbols[id] ?? "sparkles" }

    /// Una voce per ogni cosa della galleria del computer: lo controlla
    /// `phone_protocol_fixtures_test.dart`.
    static let symbols: [String: String] = [
        "reel": "iphone",
        "spot": "megaphone",
        "tutorial": "list.number",
        "vlog": "play.rectangle",
        "post": "square.stack",
        "logo": "seal",
        "social-kit": "square.grid.2x2",
        "launch": "paperplane",
        "poster": "doc.richtext",
        "shoot": "camera",
        "product": "shippingbox",
        "free": "wand.and.stars",
        "deck": "rectangle.on.rectangle",
        "report": "chart.bar.doc.horizontal",
        "quote": "eurosign.circle",
        "article": "text.alignleft",
        "podcast": "mic",
        "music": "music.note",
        "scene-3d": "cube",
        "floor-plan": "house",
        "part": "gearshape",
        "phone-app": "apps.iphone",
        "site": "globe",
        "scroll-site": "scroll",
        "web-app": "macwindow",
        "account-app": "person.crop.circle",
        "desktop-app": "desktopcomputer",
        "game": "gamecontroller",
        "telegram-bot": "bubble.left.and.bubble.right",
        "data": "chart.xyaxis.line",
        "extension": "puzzlepiece.extension",
        "terminal-tool": "terminal",
        "api": "point.3.connected.trianglepath.dotted",
        "library": "books.vertical",
        "native": "cpu",
        "blank": "folder",
    ]
}

/// Uno scaffale della galleria, con quello che c'è sopra.
public struct PhoneOutcomeShelf: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let outcomes: [PhoneOutcome]
}

/// Cosa sa creare il computer per questo telefono.
public struct PhoneProjectGallery: Equatable, Sendable {
    public let shelves: [PhoneOutcomeShelf]
    /// «Può far lavorare l'agente» è acceso per questo telefono: si crea
    /// anche ciò che esegue comandi.
    public let canRunAgent: Bool

    public init(shelves: [PhoneOutcomeShelf], canRunAgent: Bool) {
        self.shelves = shelves
        self.canRunAgent = canRunAgent
    }

    /// Nil da un computer di prima, che non manda la galleria: non si crea
    /// niente a metà, si dice di aggiornarlo.
    public static func parse(_ result: LinkJSON) -> PhoneProjectGallery? {
        guard let raw = result["outcomes"]?.array else { return nil }
        let outcomes = raw.compactMap(PhoneOutcome.parse)
        let shelves: [PhoneOutcomeShelf] = (result["groups"]?.array ?? []).compactMap { group in
            guard let id = group["id"]?.string else { return nil }
            let on = outcomes.filter { $0.group == id }
            guard !on.isEmpty else { return nil }
            return PhoneOutcomeShelf(id: id, label: group["label"]?.string ?? id, outcomes: on)
        }
        return PhoneProjectGallery(shelves: shelves, canRunAgent: result["canRunAgent"]?.bool == true)
    }

    public var outcomes: [PhoneOutcome] { shelves.flatMap(\.outcomes) }

    public func outcome(_ id: String?) -> PhoneOutcome? {
        guard let id else { return nil }
        return outcomes.first { $0.id == id }
    }

    /// Per crearla serve un permesso che questo telefono non ha.
    public func isLocked(_ outcome: PhoneOutcome) -> Bool { outcome.runs && !canRunAgent }

    /// Le cose di cui parla [text], la più probabile prima: vale quello che
    /// si nomina per primo («un reel sulla mia app» è un reel), e la parola
    /// che si sta ancora scrivendo. Come `rankOutcomes` sul computer.
    public func matching(_ text: String) -> [PhoneOutcome] {
        let said = Self.folded(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let typing = said.last else { return [] }
        var found: [(outcome: PhoneOutcome, at: Int, length: Int, order: Int)] = []
        for (order, outcome) in outcomes.enumerated() {
            var best: (at: Int, length: Int)?
            func take(_ at: Int, _ length: Int) {
                guard let current = best else { return best = (at, length) }
                if at < current.at || (at == current.at && length > current.length) { best = (at, length) }
            }
            for word in outcome.words + [outcome.label] {
                let wanted = Self.folded(word)
                    .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                guard !wanted.isEmpty else { continue }
                if let at = said.firstIndex(of: wanted[0]), Array(said[at...].prefix(wanted.count)) == wanted {
                    take(at, word.count)
                }
                if typing.count >= 3, wanted.contains(where: { $0.hasPrefix(typing) }) {
                    take(said.count - 1, typing.count)
                }
            }
            if let best { found.append((outcome, best.at, best.length, order)) }
        }
        return found.sorted {
            if $0.at != $1.at { return $0.at < $1.at }
            if $0.length != $1.length { return $0.length > $1.length }
            return $0.order < $1.order
        }.map(\.outcome)
    }

    /// Minuscole e senza accenti: sulla tastiera del telefono si saltano.
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "it"))
    }
}

/// Cosa ha deciso la persona per il progetto, prima di «Crea».
public struct PhoneProjectIdea: Equatable, Sendable {
    /// Quanto accetta il computer: più lunghi li rifiuta
    /// (`phone_project_create.dart`).
    public static let nameLimit = 80
    public static let aboutLimit = 4000

    public let outcome: PhoneOutcome
    public var about = ""
    /// Vuoto = lo trova il computer, dalle parole della persona.
    public var name = ""
    /// Le scelte toccate: scelta → opzione.
    public var picked: [String: String] = [:]
    /// L'assistente comincia a costruire appena il progetto c'è.
    public var start = true

    public init(_ outcome: PhoneOutcome) {
        self.outcome = outcome
    }

    public func option(of choice: PhoneOutcomeChoice) -> String { picked[choice.id] ?? choice.start }

    /// I parametri di `project.create`.
    public var params: [String: LinkJSON] {
        let about = Self.cleaned(about, max: Self.aboutLimit)
        let name = Self.cleaned(name, max: Self.nameLimit)
        var params: [String: LinkJSON] = [
            "outcome": .string(outcome.id),
            "autoName": .bool(name.isEmpty),
            "description": .string(about),
            "choices": .object(Dictionary(
                uniqueKeysWithValues: outcome.choices.map { ($0.id, .string(option(of: $0))) }
            )),
        ]
        if !name.isEmpty { params["name"] = .string(name) }
        if !outcome.files { params["start"] = .bool(start && !about.isEmpty) }
        return params
    }

    /// Senza spazi ai bordi e non oltre [max], contati come li conta il
    /// computer (unità UTF-16: un'emoji ne vale due o più).
    private static func cleaned(_ text: String, max: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf16.count > max else { return trimmed }
        var out = ""
        var used = 0
        for character in trimmed {
            used += character.utf16.count
            if used > max { break }
            out.append(character)
        }
        return out
    }
}

/// Il progetto appena creato sul computer.
public struct PhoneMadeProject: Equatable, Sendable {
    public let path: String
    public let name: String
    /// L'assistente ha già cominciato a costruirlo.
    public let agentStarted: Bool

    public init(path: String, name: String, agentStarted: Bool) {
        self.path = path
        self.name = name
        self.agentStarted = agentStarted
    }
}

/// Com'è messa una creazione sul computer (`project.creation`).
public enum PhoneProjectCreation: Equatable, Sendable {
    /// Da 0 a 1, o nil finché il computer non sa quanti passi sono; il passo
    /// in corso, nelle parole del computer. [waiting]: il computer non
    /// risponde, si riprova da soli.
    case running(progress: Double?, step: String?, waiting: Bool)
    case done(PhoneMadeProject)
    /// Nil se non si sa com'è finita: BrainiacPlus è ripartito nel frattempo.
    case failed(String?)

    public static let begun = PhoneProjectCreation.running(progress: nil, step: nil, waiting: false)

    /// L'id da seguire, nella risposta a `project.create`.
    public static func id(in answer: LinkJSON) -> String? { answer["creation"]?.string }

    /// I parametri di `project.creation`.
    public static func follow(_ id: String) -> [String: LinkJSON] { ["creation": .string(id)] }

    public static func parse(_ status: LinkJSON) -> PhoneProjectCreation {
        switch status["phase"]?.string {
        case "running":
            let done = status["done"]?.int ?? 0
            let total = status["total"]?.int ?? 0
            return .running(
                progress: total > 0 ? min(1, max(0, Double(done) / Double(total))) : nil,
                step: status["step"]?.string,
                waiting: false
            )
        case "done":
            guard let path = status["path"]?.string, !path.isEmpty else { return .failed(nil) }
            return .done(PhoneMadeProject(
                path: path,
                name: status["name"]?.string ?? ComputerCopy.projectName(path) ?? path,
                agentStarted: status["agent"]?.bool == true
            ))
        case "failed":
            return .failed(status["message"]?.string)
        default:
            return .failed(nil)
        }
    }
}

/// Le frasi di «Nuovo progetto».
public enum CreationCopy {
    public static let title = "Nuovo progetto"
    public static let question = "Cosa vuoi creare?"
    public static let how = "Scrivilo con parole tue, oppure scegli una scheda."
    public static let searchPrompt = "Un reel su come faccio il pane"
    public static let noMatch =
        "Da queste parole non capisco da che scheda partire: scegline una qui sotto, o parti da un'idea libera."
    public static let about = "Di cosa parla?"
    public static let aboutApp = "Cosa deve fare?"
    public static let name = "Nome del progetto"
    public static let nameHint = "Se lo lasci vuoto lo trovo io."
    public static let start = "L'assistente comincia subito"
    public static let startHint = "Appena il progetto c'è, costruisce quello che hai scritto qui sopra."
    public static let create = "Crea"
    public static let making = "Il computer lo sta creando…"
    public static let canLeave =
        "Ci può volere qualche minuto. Se chiudi, il computer va avanti e lo ritrovi fra i progetti."
    public static let waiting = "Il computer non risponde: riprovo da solo."
    public static let lost = "Non so com'è finita: guarda fra i progetti, potrebbe esserci già."
    public static let agentStarted = "L'assistente ha già cominciato a costruirlo sul computer."
    public static let whatNow = "Da dove cominciamo?"
    public static let open = "Apri il progetto"
    public static let lockedTitle = "Serve un permesso dal computer"
    public static let lockedRetry = "L'ho acceso, riprova"
    public static let stillLocked = "Il computer dice che il permesso è ancora spento."
    public static let oldComputer =
        "Il computer non crea ancora progetti da qui: aggiorna BrainiacPlus sul computer."

    public static func example(_ hint: String) -> String { "Per esempio: \(hint)" }

    public static func onComputer(_ name: String) -> String { "«\(name)» è sul computer." }

    /// Dove mettere foto, video e testi: da qui non si mandano ancora.
    public static func materials(_ name: String) -> String {
        "Foto, video e testi che hai già: mettili dal computer nella cartella «inbox» di «\(name)», l'assistente li usa da lì."
    }

    public static func locked(_ outcome: PhoneOutcome) -> String {
        "Per creare «\(outcome.label)» il computer esegue dei comandi. Sul computer apri Impostazioni → Telefoni e accendi «Può far lavorare l'agente» per questo \(ThisDevice.name)."
    }

    /// Sotto il nome di un progetto: cosa si sta creando e di cosa parla.
    public static func line(_ project: PhoneProjectItem, in gallery: PhoneProjectGallery?) -> String? {
        let parts = [gallery?.outcome(project.outcome)?.label, project.description]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
