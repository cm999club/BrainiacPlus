import Foundation

// Le letture di sessione nuove (skill, domande in attesa, identità, rinomina),
// lette come le legge la scheda Flutter. Le forme sono le fixture
// `session_skills_list`, `session_skills_get`, `session_interactions_list`,
// `session_project_identity`, che leggono anche i test Dart. Un campo che manca
// non rompe l'elenco: si scarta solo ciò che non ha identità.

/// Una skill del progetto: nome e prima riga. Il corpo è `PhoneSkillBody`.
public struct PhoneSkillItem: Equatable, Sendable {
    public let name: String
    public let description: String

    public init(name: String, description: String) {
        self.name = name
        self.description = description
    }

    /// Senza nome non è una skill: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneSkillItem? {
        guard case .object? = raw else { return nil }
        let name = raw?["name"]?.string ?? ""
        guard !name.isEmpty else { return nil }
        return PhoneSkillItem(name: name, description: raw?["description"]?.string ?? "")
    }
}

/// Il corpo di una skill per «Usa». Il telefono lo mette nel campo, non lo invia.
/// `truncated`: il PC l'ha tagliato.
public struct PhoneSkillBody: Equatable, Sendable {
    public let name: String
    public let content: String
    public let truncated: Bool

    public init(name: String, content: String, truncated: Bool) {
        self.name = name
        self.content = content
        self.truncated = truncated
    }

    /// Senza testo non c'è corpo: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneSkillBody? {
        guard case .object? = raw else { return nil }
        guard let content = raw?["content"]?.string else { return nil }
        return PhoneSkillBody(
            name: raw?["name"]?.string ?? "",
            content: content,
            truncated: raw?["truncated"]?.bool ?? false
        )
    }
}

/// Un'opzione di una domanda, con la sua spiegazione se c'è.
public struct PhoneOptionItem: Equatable, Sendable {
    public let label: String
    public let description: String?
    /// La scelta che il Core consiglia.
    public let isRecommended: Bool
    /// Come viene questa scelta: un testo, un disegno di caratteri, del codice.
    public let preview: String?

    public init(label: String, description: String?, isRecommended: Bool = false, preview: String? = nil) {
        self.label = label
        self.description = description
        self.isRecommended = isRecommended
        self.preview = preview
    }

    public static func parse(_ raw: LinkJSON?) -> PhoneOptionItem? {
        guard case .object? = raw else { return nil }
        let label = raw?["label"]?.string ?? ""
        guard !label.isEmpty else { return nil }
        return PhoneOptionItem(
            label: label,
            description: raw?["description"]?.string,
            isRecommended: raw?["recommended"]?.bool == true,
            preview: raw?["preview"]?.string
        )
    }
}

/// Una domanda dentro una card.
public struct PhoneQuestionItem: Equatable, Sendable {
    public let header: String
    public let question: String
    public let options: [PhoneOptionItem]
    public let multiSelect: Bool
    public let allowText: Bool

    public init(
        header: String,
        question: String,
        options: [PhoneOptionItem],
        multiSelect: Bool,
        allowText: Bool
    ) {
        self.header = header
        self.question = question
        self.options = options
        self.multiSelect = multiSelect
        self.allowText = allowText
    }

    /// Senza testo della domanda non si mostra: nil. «Altro…» è sì, salvo che il
    /// PC dica `allowText: false`.
    public static func parse(_ raw: LinkJSON?) -> PhoneQuestionItem? {
        guard case .object? = raw else { return nil }
        let question = raw?["question"]?.string ?? ""
        guard !question.isEmpty else { return nil }
        return PhoneQuestionItem(
            header: raw?["header"]?.string ?? "",
            question: question,
            options: (raw?["options"]?.array ?? []).compactMap(PhoneOptionItem.parse),
            multiSelect: raw?["multiSelect"]?.bool ?? false,
            allowText: raw?["allowText"]?.bool ?? true
        )
    }
}

/// Una richiesta in attesa del computer. Una domanda (`isApproval` falso) ha
/// `questions`; un'approvazione no, e non si risponde dal telefono.
public struct PhoneInteractionItem: Equatable, Sendable {
    public let id: String
    public let isApproval: Bool
    public let title: String
    public let project: String?
    public let sessionId: String?
    public let questions: [PhoneQuestionItem]
    /// Un'approvazione che anche il telefono può decidere: solo un invio
    /// WhatsApp chiesto dalla persona. Le altre restano sul computer.
    public let phoneDecides: Bool
    /// Il messaggio di quell'invio, come partirà; di una domanda, il dettaglio.
    public let detail: String?
    /// L'agente passa il browser del computer alla persona.
    public let handoff: PhoneHandoffItem?
    /// Si può lasciar decidere all'agente («Salta»).
    public let canSkip: Bool

    public init(
        id: String,
        isApproval: Bool,
        title: String,
        project: String?,
        sessionId: String?,
        questions: [PhoneQuestionItem],
        phoneDecides: Bool = false,
        detail: String? = nil,
        handoff: PhoneHandoffItem? = nil,
        canSkip: Bool = false
    ) {
        self.id = id
        self.isApproval = isApproval
        self.title = title
        self.project = project
        self.sessionId = sessionId
        self.questions = questions
        self.phoneDecides = phoneDecides
        self.detail = detail
        self.handoff = handoff
        self.canSkip = canSkip
    }

    /// Si risponde solo a una domanda con almeno una domanda dentro.
    public var answerable: Bool { !isApproval && !questions.isEmpty }

    /// Senza id non si risponde a nulla: nil. Un `kind` diverso da `question`
    /// è un'approvazione, come nell'app Flutter.
    public static func parse(_ raw: LinkJSON?) -> PhoneInteractionItem? {
        guard case .object? = raw else { return nil }
        let id = raw?["id"]?.string ?? ""
        guard !id.isEmpty else { return nil }
        return PhoneInteractionItem(
            id: id,
            isApproval: raw?["kind"]?.string != "question",
            title: raw?["title"]?.string ?? "",
            project: raw?["project"]?.string,
            sessionId: raw?["sessionId"]?.string,
            questions: (raw?["questions"]?.array ?? []).compactMap(PhoneQuestionItem.parse),
            phoneDecides: raw?["phoneDecides"]?.bool == true,
            detail: raw?["detail"]?.string,
            handoff: PhoneHandoffItem.parse(raw?["handoff"]),
            canSkip: raw?["canSkip"]?.bool == true
        )
    }
}

/// Un colore dell'identità: chiaro e scuro, hex `#RRGGBB`.
public struct PhoneIdentityPairItem: Equatable, Sendable {
    public var light: String
    public var dark: String

    public init(light: String, dark: String) {
        self.light = light
        self.dark = dark
    }

    public static func parse(_ raw: LinkJSON?) -> PhoneIdentityPairItem? {
        guard case .object? = raw else { return nil }
        let light = raw?["light"]?.string ?? ""
        let dark = raw?["dark"]?.string ?? ""
        guard !light.isEmpty, !dark.isEmpty else { return nil }
        return PhoneIdentityPairItem(light: light, dark: dark)
    }
}

/// L'identità del progetto: testo, colori, font, e se ci sono i file del logo.
/// La pagina «Brand» ne modifica una copia (vedi `PhoneBrand`). Niente byte del logo: il logo ha la sua lettura (vedi
/// `PhoneLogoItem`).
public struct PhoneIdentityItem: Equatable, Sendable {
    public var name: String
    public var tagline: String
    public var primary: String
    public var secondary: String?
    public var accent: String?
    public var schemes: String
    public var background: PhoneIdentityPairItem?
    public var surface: PhoneIdentityPairItem?
    public var text: PhoneIdentityPairItem?
    public var fontDisplay: String?
    public var fontBody: String?
    public var fontMono: String?
    public var hasPngLogo: Bool
    public var hasSvgLogo: Bool

    public init(
        name: String,
        tagline: String,
        primary: String,
        secondary: String?,
        accent: String?,
        schemes: String,
        background: PhoneIdentityPairItem?,
        surface: PhoneIdentityPairItem?,
        text: PhoneIdentityPairItem?,
        fontDisplay: String?,
        fontBody: String?,
        fontMono: String?,
        hasPngLogo: Bool,
        hasSvgLogo: Bool
    ) {
        self.name = name
        self.tagline = tagline
        self.primary = primary
        self.secondary = secondary
        self.accent = accent
        self.schemes = schemes
        self.background = background
        self.surface = surface
        self.text = text
        self.fontDisplay = fontDisplay
        self.fontBody = fontBody
        self.fontMono = fontMono
        self.hasPngLogo = hasPngLogo
        self.hasSvgLogo = hasSvgLogo
    }

    /// Senza nome o senza colore primario non è un'identità: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneIdentityItem? {
        guard case .object? = raw else { return nil }
        let name = raw?["name"]?.string ?? ""
        let primary = raw?["primary"]?.string ?? ""
        guard !name.isEmpty, !primary.isEmpty else { return nil }
        let colors = raw?["colors"]
        let fonts = raw?["fonts"]
        let logo = raw?["logo"]
        func text(_ value: LinkJSON?) -> String? {
            guard let s = value?.string, !s.isEmpty else { return nil }
            return s
        }
        return PhoneIdentityItem(
            name: name,
            tagline: raw?["tagline"]?.string ?? "",
            primary: primary,
            secondary: text(raw?["secondary"]),
            accent: text(raw?["accent"]),
            schemes: raw?["schemes"]?.string ?? "both",
            background: PhoneIdentityPairItem.parse(colors?["background"]),
            surface: PhoneIdentityPairItem.parse(colors?["surface"]),
            text: PhoneIdentityPairItem.parse(colors?["text"]),
            fontDisplay: text(fonts?["display"]),
            fontBody: text(fonts?["body"]),
            fontMono: text(fonts?["mono"]),
            hasPngLogo: logo?["png"]?.bool == true,
            hasSvgLogo: logo?["svg"]?.bool == true
        )
    }
}

/// Il logo PNG del progetto per la vista identità: byte e proporzione. Solo PNG,
/// con tetto (il PC dice `tooLarge` se è più grande).
public struct PhoneLogoItem: Equatable, Sendable {
    public let bytes: Data
    public let width: Double
    public let height: Double

    public init(bytes: Data, width: Double, height: Double) {
        self.bytes = bytes
        self.width = width
        self.height = height
    }

    /// Senza byte decodificabili o con altezza nulla: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneLogoItem? {
        guard case .object? = raw else { return nil }
        guard let text = raw?["base64"]?.string, let bytes = Data(base64Encoded: text) else {
            return nil
        }
        let width = Double(raw?["width"]?.int ?? 1)
        let height = Double(raw?["height"]?.int ?? 1)
        guard height > 0 else { return nil }
        return PhoneLogoItem(bytes: bytes, width: width, height: height)
    }
}

/// Il Core, un agente o un sottoagente con il suo stato.
public struct PhoneSubagentItem: Equatable, Sendable {
    public let title: String
    public let status: String

    public init(title: String, status: String) {
        self.title = title
        self.status = status
    }
}

public struct PhoneAgentItem: Equatable, Sendable {
    public let id: String
    public let status: String
    public let prompt: String
    public let project: String?
    public let steps: Int
    public let subagents: [PhoneSubagentItem]

    public init(id: String, status: String, prompt: String, project: String?, steps: Int, subagents: [PhoneSubagentItem]) {
        self.id = id
        self.status = status
        self.prompt = prompt
        self.project = project
        self.steps = steps
        self.subagents = subagents
    }

    public var running: Bool { status == "running" }

    /// Senza id non è un agente: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneAgentItem? {
        guard case .object? = raw else { return nil }
        let id = raw?["id"]?.string ?? ""
        guard !id.isEmpty else { return nil }
        return PhoneAgentItem(
            id: id,
            status: raw?["status"]?.string ?? "",
            prompt: raw?["prompt"]?.string ?? "",
            project: raw?["project"]?.string,
            steps: raw?["steps"]?.int ?? 0,
            subagents: (raw?["subagents"]?.array ?? []).compactMap { sub in
                guard case .object = sub else { return nil }
                return PhoneSubagentItem(title: sub["title"]?.string ?? "", status: sub["status"]?.string ?? "")
            }
        )
    }
}

/// Un errore recente: dove, quando, e il testo tagliato dal PC.
public struct PhoneErrorItem: Equatable, Sendable {
    public let at: Date?
    public let where_: String
    public let project: String?
    public let sessionId: String?
    public let text: String

    public init(at: Date?, where_: String, project: String?, sessionId: String?, text: String) {
        self.at = at
        self.where_ = where_
        self.project = project
        self.sessionId = sessionId
        self.text = text
    }

    public static func parse(_ raw: LinkJSON?) -> PhoneErrorItem? {
        guard case .object? = raw else { return nil }
        return PhoneErrorItem(
            at: raw?["at"]?.string.flatMap(PhoneChatItem.parseISODate),
            where_: raw?["where"]?.string ?? "",
            project: raw?["project"]?.string,
            sessionId: raw?["sessionId"]?.string,
            text: raw?["text"]?.string ?? ""
        )
    }
}

/// Il motore adesso: se sta elaborando, quale modello e la velocità.
public struct PhoneEngineItem: Equatable, Sendable {
    public let busy: Bool
    public let model: String?
    public let tokensPerSecond: Double?

    public init(busy: Bool, model: String?, tokensPerSecond: Double?) {
        self.busy = busy
        self.model = model
        self.tokensPerSecond = tokensPerSecond
    }

    /// Senza il campo `busy` non c'è stato del motore: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneEngineItem? {
        guard case .object? = raw else { return nil }
        guard let busy = raw?["busy"]?.bool else { return nil }
        var rate: Double?
        if case .number(let value)? = raw?["tokensPerSecond"] { rate = value }
        return PhoneEngineItem(busy: busy, model: raw?["model"]?.string, tokensPerSecond: rate)
    }
}

/// Se internet funziona sul computer, come lo dice il suo sistema. Un
/// computer di prima, o che non lo sa: nil, e non si mostra niente.
public enum PhoneInternet: String, Equatable, Sendable {
    case online, connected, limited, offline

    public var works: Bool { self == .online || self == .connected }
}

/// Lo stato del PC per la Home (`status.get`).
public struct PhoneStatusItem: Equatable, Sendable {
    public let busy: Bool
    public let project: String?
    public let agents: [PhoneAgentItem]
    public let services: [(name: String, up: Bool?)]
    public let cpu: Int?
    public let memory: Int?
    public let disk: Int?
    public let errors: [PhoneErrorItem]
    public let engine: PhoneEngineItem?
    public let internet: PhoneInternet?

    public init(busy: Bool, project: String?, agents: [PhoneAgentItem], services: [(name: String, up: Bool?)], cpu: Int?, memory: Int?, disk: Int?, errors: [PhoneErrorItem], engine: PhoneEngineItem? = nil, internet: PhoneInternet? = nil) {
        self.engine = engine
        self.internet = internet
        self.busy = busy
        self.project = project
        self.agents = agents
        self.services = services
        self.cpu = cpu
        self.memory = memory
        self.disk = disk
        self.errors = errors
    }

    public static func == (lhs: PhoneStatusItem, rhs: PhoneStatusItem) -> Bool {
        lhs.busy == rhs.busy && lhs.project == rhs.project && lhs.agents == rhs.agents
            && lhs.cpu == rhs.cpu && lhs.memory == rhs.memory && lhs.disk == rhs.disk
            && lhs.errors == rhs.errors && lhs.engine == rhs.engine
            && lhs.internet == rhs.internet
            && lhs.services.map { "\($0.name)|\(String(describing: $0.up))" }
                == rhs.services.map { "\($0.name)|\(String(describing: $0.up))" }
    }

    /// Senza la parte del Core non c'è stato: nil.
    public static func parse(_ raw: LinkJSON?) -> PhoneStatusItem? {
        guard case .object? = raw else { return nil }
        guard let core = raw?["core"], case .object = core else { return nil }
        let machine = raw?["machine"]
        return PhoneStatusItem(
            busy: core["busy"]?.bool == true,
            project: core["project"]?.string,
            agents: (raw?["agents"]?.array ?? []).compactMap(PhoneAgentItem.parse),
            services: (raw?["services"]?.array ?? []).compactMap { svc in
                guard let name = svc["name"]?.string else { return nil }
                return (name: name, up: svc["up"]?.bool)
            },
            cpu: machine?["cpu"]?.int,
            memory: machine?["memory"]?.int,
            disk: machine?["disk"]?.int,
            errors: (raw?["errors"]?.array ?? []).compactMap(PhoneErrorItem.parse),
            engine: PhoneEngineItem.parse(raw?["engine"]),
            internet: raw?["internet"]?.string.flatMap(PhoneInternet.init)
        )
    }
}

/// Le letture della sessione nuove, dal risultato di ciascun metodo.
public extension SessionResults {
    /// `project.logo` risponde `{logo: …}`; senza logo, o troppo grande: nil.
    public static func logo(from result: LinkJSON) -> PhoneLogoItem? {
        PhoneLogoItem.parse(result["logo"])
    }

    public static func skills(from result: LinkJSON) -> [PhoneSkillItem] {
        (result["skills"]?.array ?? []).compactMap(PhoneSkillItem.parse)
    }

    public static func skillBody(from result: LinkJSON) -> PhoneSkillBody? {
        PhoneSkillBody.parse(result)
    }

    public static func interactions(from result: LinkJSON) -> [PhoneInteractionItem] {
        (result["interactions"]?.array ?? []).compactMap(PhoneInteractionItem.parse)
    }

    /// Lo stato per la Home.
    public static func status(from result: LinkJSON) -> PhoneStatusItem? {
        PhoneStatusItem.parse(result)
    }

    /// Il risultato di `chat.stop`: cosa si è fermato (`reply`, `task`) o nil
    /// se non c'era niente da fermare.
    public static func stopped(from result: LinkJSON) -> String? {
        result["stopped"]?.string
    }

    /// Se questo telefono può rispondere alle domande (il permesso del PC).
    /// Assente: no.
    public static func canAnswer(from result: LinkJSON) -> Bool {
        result["canAnswer"]?.bool == true
    }

    /// `project.identity` risponde `{identity: …}`; senza identità: nil.
    public static func identity(from result: LinkJSON) -> PhoneIdentityItem? {
        PhoneIdentityItem.parse(result["identity"])
    }

    /// Il titolo che il PC ha salvato dopo `chat.rename`.
    public static func renamedTitle(from result: LinkJSON) -> String? {
        result["title"]?.string
    }
}
