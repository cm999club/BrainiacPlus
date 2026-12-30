import Foundation

// Le parole della plancia e delle sue pagine: cosa dice il titolo, cosa dice
// «lei», quale disegno copre un progetto. Solo Foundation, così si provano
// con `swift test` su Linux.

public enum BoardCopy {
    public static let title = "Plancia"
    public static let linkTitle = "Collega il tuo computer"
    public static let linkWhy =
        "Progetti, chat, agenti e modelli del computer si guidano da qui. Sul computer apri Impostazioni → Telefoni e inquadra il QR."
    public static let invite = "Cosa creiamo adesso?"
    public static let ask = "Chiedi, o racconta cosa vuoi creare…"

    /// Sotto il titolo: chi lavora e se qualcosa aspetta la persona. Nil
    /// finché il computer non ha detto niente.
    public static func headline(_ status: PhoneStatusItem?, waiting: Int) -> String? {
        guard let status else { return nil }
        return "\(working(status)), \(waitingLine(waiting))"
    }

    private static func working(_ status: PhoneStatusItem) -> String {
        let busy = status.agents.filter(\.running).count
        if busy > 0 { return busy == 1 ? "Un agente al lavoro" : "\(busy) agenti al lavoro" }
        return status.busy ? "Il Core sta lavorando" : "Tutto tranquillo"
    }

    static func waitingLine(_ waiting: Int) -> String {
        switch waiting {
        case 0: return "niente ti aspetta"
        case 1: return "una domanda aspetta te"
        default: return "\(waiting) domande aspettano te"
        }
    }

    /// Quello che dice «lei», in poche parole: prima ciò che serve alla
    /// persona, poi ciò che succede.
    public static func said(_ status: PhoneStatusItem?, waiting: Int) -> String {
        if waiting > 0 { return waiting == 1 ? "Ho una domanda per te" : "Ho \(waiting) domande per te" }
        guard let status else { return "Eccomi" }
        if let agent = status.agents.first(where: \.running) {
            if let name = ComputerCopy.projectName(agent.project) { return "Lavoro su \(name)" }
            return "Sto lavorando"
        }
        return status.busy ? "Ci sto pensando" : "Che cosa facciamo?"
    }

    /// «Agente al lavoro · rete7 · 3 passi».
    public static func agent(_ agent: PhoneAgentItem) -> String {
        var parts = [ComputerCopy.agentStatus(agent.status).capitalizedFirst]
        if let name = ComputerCopy.projectName(agent.project) { parts.append(name) }
        if agent.steps > 0 { parts.append(agent.steps == 1 ? "1 passo" : "\(agent.steps) passi") }
        return parts.joined(separator: " · ")
    }

    /// Il progetto da cui ripartire: quello su cui il computer è adesso, se
    /// no il primo dell'elenco.
    public static func resume(
        _ projects: [PhoneProjectItem], focus: PhoneFocus?, status: PhoneStatusItem?
    ) -> PhoneProjectItem? {
        let now = [focus?.chat?.project, status?.project].compactMap { $0 }
        return now.lazy.compactMap { path in projects.first { $0.path == path } }.first ?? projects.first
    }

    /// «12 KB», «3,4 MB»: la misura di un file, non di un modello.
    public static func fileSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) byte" }
        if bytes < 1_048_576 { return "\(Int((Double(bytes) / 1024).rounded())) KB" }
        return ModelsCopy.size(bytes)
    }

    /// Quando tocca a un'attività: «oggi alle 18:00», «domani alle 08:00»,
    /// «lun 28 dic alle 08:00».
    public static func upcoming(
        _ date: Date, now: Date = Date(), calendar: Calendar = .current
    ) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let clock = "\(two(time.hour ?? 0)):\(two(time.minute ?? 0))"
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch days {
        case 0: return "oggi alle \(clock)"
        case 1: return "domani alle \(clock)"
        default:
            let day = calendar.dateComponents([.weekday, .day, .month], from: date)
            let week = ["dom", "lun", "mar", "mer", "gio", "ven", "sab"][((day.weekday ?? 1) - 1) % 7]
            let month = [
                "gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov", "dic",
            ][((day.month ?? 1) - 1) % 12]
            return "\(week) \(day.day ?? 1) \(month) alle \(clock)"
        }
    }

    private static func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
}

/// Il disegno che copre un progetto: quello della cosa che si sta creando, o
/// per un progetto nato altrove quello che somiglia di più al suo tipo.
public enum ProjectCover {
    public static func art(_ project: PhoneProjectItem, in gallery: PhoneProjectGallery? = nil) -> String {
        if let outcome = project.outcome, PhoneOutcome.symbols[outcome] != nil { return outcome }
        return byKind[project.kind] ?? "blank"
    }

    /// Che cos'è, in parole: «Reel o storia», o il tipo di progetto.
    public static func label(_ project: PhoneProjectItem, in gallery: PhoneProjectGallery?) -> String? {
        gallery?.outcome(project.outcome)?.label ?? kinds[project.kind]
    }

    private static let byKind = [
        "flutter": "phone-app", "dart": "terminal-tool", "node": "web-app", "python": "data",
        "java": "account-app", "cpp": "native", "asm": "native", "go": "api", "rust": "native",
        "blood": "terminal-tool", "web": "site",
    ]

    private static let kinds = [
        "flutter": "App Flutter", "dart": "Dart", "node": "Node", "python": "Python", "java": "Java",
        "cpp": "C e C++", "asm": "Assembly", "go": "Go", "rust": "Rust", "blood": "Blood", "web": "Sito",
        "generic": "Cartella di file",
    ]
}

/// Le frasi delle attività pianificate.
public enum AutomationCopy {
    public static let title = "Automazioni"
    public static let new = "Nuova attività"
    public static let empty = "Nessuna attività ancora. Il computer può fare da solo quello che ripeti ogni giorno."
    public static let born =
        "Nasce in pausa: la accende chi è davanti al computer, dopo averla letta."
    public static let cannotCreate =
        "Da questo \(ThisDevice.name) le attività si guardano soltanto: per crearle e farle partire, accendi «Può far lavorare l'agente» nel pannello Telefoni del computer."

    /// Le pianificazioni a un tocco, le stesse del telefono Android: cosa
    /// si legge e il cron che parte.
    public static let quick: [(label: String, cron: String)] = [
        ("Ogni giorno alle 8", "0 8 * * *"),
        ("Nei giorni feriali alle 9", "0 9 * * 1-5"),
        ("Ogni lunedì alle 9", "0 9 * * 1"),
        ("Ogni ora", "0 * * * *"),
    ]

    /// La riga sotto il nome.
    public static func line(_ item: PhoneAutomationItem, now: Date = Date()) -> String {
        var parts: [String] = []
        if let when = item.when { parts.append(when.capitalizedFirst) }
        if item.isRunning {
            parts.append("sta lavorando")
        } else if item.standing == .active, let next = item.nextRun {
            parts.append("prossima \(BoardCopy.upcoming(next, now: now))")
        }
        return parts.joined(separator: " · ")
    }

    /// Com'è andata finora.
    public static func history(_ item: PhoneAutomationItem, now: Date = Date()) -> String? {
        guard item.runs > 0 else { return nil }
        var parts = [item.runs == 1 ? "Partita una volta" : "Partita \(item.runs) volte"]
        if item.failures > 0 { parts.append(item.failures == 1 ? "una non riuscita" : "\(item.failures) non riuscite") }
        if let last = item.lastRun { parts.append("l'ultima \(ChatCopy.since(last, now: now))") }
        return parts.joined(separator: ", ")
    }

    /// I parametri di `automations.create`, o nil se manca qualcosa. Il
    /// computer legge sia un cron sia una frase («ogni venerdì alle 18»).
    public static func params(name: String, instruction: String, schedule: String) -> [String: LinkJSON]? {
        guard let name = ChatCompose.cleaned(name), let instruction = ChatCompose.cleaned(instruction),
              let schedule = ChatCompose.cleaned(schedule)
        else { return nil }
        return ["name": .string(name), "instruction": .string(instruction), "schedule": .string(schedule)]
    }
}

public extension String {
    /// La prima lettera maiuscola, il resto com'è.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
