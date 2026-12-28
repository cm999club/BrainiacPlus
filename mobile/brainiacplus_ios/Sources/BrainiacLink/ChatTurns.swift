import Foundation

// Da una fila di messaggi di una run dell'agente a una risposta sola: i
// passaggi da una parte, ciò che la persona voleva sapere dall'altra. Le
// stesse regole della chat del computer e di Android
// (`ai_assistant/services/agent_turn.dart`, `tool_result_format.dart`).

/// Uno strumento usato in un passaggio, col suo esito.
public struct ToolOutcome: Equatable, Sendable {
    /// Cosa ha fatto, come lo scrive il computer: «Comando», «Google · get events».
    public let title: String
    /// Il simbolo SF della riga.
    public let symbol: String
    /// Su cosa: un comando, un file, una ricerca.
    public let target: String?
    public let isOk: Bool
    public let output: String
    /// `done` chiude la run, non fa niente.
    let closes: Bool
}

/// Un passaggio della run: quello che il modello ha scritto e gli strumenti
/// che ha usato.
public struct AgentStep: Equatable, Sendable, Identifiable {
    public let id: String
    public let prose: String
    public let outcomes: [ToolOutcome]
    /// I box che il computer ha letto dai suoi strumenti.
    public var boxes: [ChatBox] = []

    /// Chiude la run invece di usare strumenti: la sua prosa è una risposta.
    var closes: Bool { outcomes.allSatisfy { $0.closes && $0.isOk } }

    private static let header = Pattern(#"^\*\*([✓✗]) ([^*\n]+)\*\*(?: `([^`]*)`)?"#, multiline: true)
    private static let gate = Pattern(#"^(🛡️|⛔|📋) \*\*QA Gate([^*\n]*)\*\*"#, multiline: true)
    private static let fencedBody = Pattern(#"^ · \d+ (?:riga|righe)\n(`{3,})[^\n`]*\n"#)
    private static let runnerNote = Pattern(#"^_([^_\n].*)_(?:\n+|$)"#)

    /// Legge un passaggio dal testo del suo messaggio.
    public static func parse(id: String, _ content: String) -> AgentStep {
        var outcomes: [ToolOutcome] = []
        var proseEnd: String.Index?
        var at = content.startIndex
        while at < content.endIndex, let head = next(content, from: at) {
            proseEnd = proseEnd ?? head.match.range.lowerBound
            let after = head.match.range.upperBound
            guard let verb = head.verb else {
                let end = next(content, from: after)?.match.range.lowerBound ?? content.endIndex
                outcomes.append(ToolOutcome(
                    title: "Verifica", symbol: "checkmark.shield", target: nil,
                    isOk: head.match.groups[0] != "⛔",
                    output: clean(String(content[after..<end]), prefix: " — "), closes: false))
                at = end
                continue
            }
            let (output, end) = body(content, from: after)
            outcomes.append(outcome(verb, head.match.groups, output))
            at = end
        }
        var prose = String(content[..<(proseEnd ?? content.endIndex)])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // La riga del runner che apre il passaggio non è del modello.
        if let note = runnerNote.first(prose) {
            prose = String(prose[note.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return AgentStep(id: id, prose: prose, outcomes: outcomes)
    }

    private static func clean(_ text: String, prefix: String) -> String {
        let text = text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func body(_ content: String, from: String.Index) -> (String, String.Index) {
        let rest = String(content[from...])
        func global(_ index: String.Index) -> String.Index {
            content.utf16.index(from, offsetBy: rest.utf16.distance(from: rest.startIndex, to: index))
        }
        guard let fence = fencedBody.first(rest), let ticks = fence.groups[0] else {
            let end = rest.firstIndex(of: "\n") ?? rest.endIndex
            return (clean(String(rest[..<end]), prefix: " · "), global(end))
        }
        // La chiusura può stare subito dopo l'apertura: si cerca dalla sua
        // andata a capo compresa.
        let start = rest.index(before: fence.range.upperBound)
        guard let close = rest.range(of: "\n" + ticks, range: start..<rest.endIndex) else {
            return (String(rest[fence.range.upperBound...]), content.endIndex)
        }
        let output = close.lowerBound < fence.range.upperBound
            ? "" : String(rest[fence.range.upperBound..<close.lowerBound])
        return (output, global(close.upperBound))
    }

    private struct Head {
        let match: Pattern.Match
        /// Nil per una riga «QA Gate».
        let verb: String?
    }

    /// La prima intestazione da [from] in poi. Un grassetto del modello che
    /// le somiglia ma non nomina uno strumento resta prosa.
    private static func next(_ content: String, from: String.Index) -> Head? {
        var tool: Head?
        var search = from
        while let match = header.first(content, from: search) {
            if let verb = match.groups[1], tools[verb] != nil {
                tool = Head(match: match, verb: verb)
                break
            }
            search = match.range.upperBound
        }
        guard let gate = gate.first(content, from: from) else { return tool }
        if let tool, tool.match.range.lowerBound < gate.range.lowerBound { return tool }
        return Head(match: gate, verb: nil)
    }

    private static func outcome(_ verb: String, _ groups: [String?], _ output: String) -> ToolOutcome {
        let (name, symbol) = tools[verb] ?? ("Strumento", "wrench.and.screwdriver")
        var title = name
        var target = groups[2]
        if verb == "usa", let call = target, let slash = call.firstIndex(of: "/") {
            let server = call[..<slash]
            title = server.prefix(1).uppercased() + server.dropFirst() + " · "
                + call[call.index(after: slash)...].replacingOccurrences(of: "_", with: " ")
            target = nil
        }
        return ToolOutcome(
            title: title, symbol: symbol, target: target, isOk: groups[0] == "✓",
            output: output, closes: verb == "done")
    }

    /// I verbi con cui il computer scrive i passaggi, e come si leggono.
    private static let tools: [String: (String, String)] = [
        "legge": ("Lettura file", "doc.text"),
        "scrive": ("Scrittura file", "doc.badge.plus"),
        "modifica": ("Modifica file", "pencil"),
        "elenca": ("Elenco cartella", "folder"),
        "consulta la mappa": ("Mappa del codice", "map"),
        "cerca": ("Ricerca nei file", "magnifyingglass"),
        "esegue": ("Comando", "terminal"),
        "scarica": ("Pagina web", "globe"),
        "cerca sul web": ("Ricerca web", "globe"),
        "controlla lo stato": ("Stato della macchina", "gauge.medium"),
        "ricorda": ("Memoria", "brain"),
        "propone": ("Proposta", "lightbulb"),
        "pianifica": ("Automazione", "clock"),
        "progetti": ("Progetti", "folder"),
        "app creative": ("App creative", "paintpalette"),
        "chiede": ("Domanda", "questionmark.bubble"),
        "legge la skill": ("Skill", "book"),
        "telefono": ("Telefono", "iphone"),
        "GitHub": ("GitHub", "arrow.triangle.branch"),
        "browser": ("Browser", "safari"),
        "thread": ("Thread", "bubble.left.and.bubble.right"),
        "stanza 3D": ("Stanza 3D", "cube"),
        "WhatsApp": ("WhatsApp", "message"),
        "SEO": ("SEO", "chart.line.uptrend.xyaxis"),
        "PC": ("Computer", "desktopcomputer"),
        "generazione": ("Generazione", "sparkles"),
        "immagini": ("Immagini", "photo"),
        "usa": ("Strumento esterno", "puzzlepiece.extension"),
        // Com'erano scritti prima di avere un verbo.
        "mcp": ("Strumento esterno", "puzzlepiece.extension"),
        "verify": ("Verifica", "checkmark.shield"),
        "package": ("Pacchetto", "shippingbox"),
        "mcpScript": ("Script di strumenti", "puzzlepiece.extension"),
        "mcpSearch": ("Ricerca di strumenti", "puzzlepiece.extension"),
        "done": ("Fine", "checkmark"),
    ]
}

/// Una run dell'agente fra due messaggi della persona, come una cosa sola.
public struct AgentTurn: Equatable, Sendable {
    public let steps: [AgentStep]
    /// Sta ancora lavorando: niente è ancora la risposta.
    public let isRunning: Bool
    /// Ciò che la persona voleva sapere. Vuota finché lavora.
    public let answer: String
    /// Cosa ha fatto, in piccolo sotto la risposta.
    public let footnote: String?
    /// La run si è chiusa con un errore.
    public let isError: Bool
    public let at: Date?
    public let ms: Int?
    /// I box sotto la risposta, senza doppioni: la stessa richiesta rifatta
    /// tiene l'ultima risposta, al suo ultimo posto.
    public let boxes: [ChatBox]

    /// Gli strumenti usati, senza la chiusura.
    public var outcomes: [ToolOutcome] { steps.flatMap(\.outcomes).filter { !$0.closes } }

    private static let alarms = ["⚠", "⏸", "⏹", "⛔", "❌"]
    private static let quiet = ["✅", "ℹ", "📋"]
    private static let noFilesTail = ", nessun file scritto dall'agente."
    private static let autopilot = Pattern(#"\n\n_(Autopilota: [^\n]*)_\s*$"#)

    init(steps: [AgentStep], report: PhoneChatMessage?, isRunning: Bool, last: PhoneChatMessage) {
        var status: String?
        var summary = report?.content ?? ""
        var note: String?
        var needsReading = false
        if let report, !report.isError {
            summary = report.content.trimmingCharacters(in: .whitespacesAndNewlines)
            needsReading = Self.alarms.contains(where: summary.hasPrefix)
            if !needsReading, let tail = Self.autopilot.first(summary) {
                note = tail.groups[0]
                summary = String(summary[..<tail.range.lowerBound])
            }
            if Self.quiet.contains(where: summary.hasPrefix) {
                let cut = summary.range(of: "\n\n")
                status = String(summary[..<(cut?.lowerBound ?? summary.endIndex)])
                summary = cut.map { String(summary[$0.upperBound...]) } ?? ""
            }
        }
        // La prosa che chiude e il riassunto dicono spesso la stessa cosa:
        // vince la più ricca, l'altra resta nei passaggi.
        var steps = steps
        var answer = summary.isEmpty ? status ?? "" : summary
        if !isRunning, let closing = steps.last, closing.closes, !closing.prose.isEmpty,
           report?.isError != true, !needsReading,
           report == nil || closing.prose.count >= summary.count {
            answer = closing.prose
            steps.removeLast()
        }
        self.steps = steps.filter { !$0.prose.isEmpty || $0.outcomes.contains { !$0.closes } }
        self.isRunning = isRunning
        self.answer = answer
        boxes = steps.flatMap(\.boxes).reduce(into: []) { kept, box in
            kept.removeAll { $0.id == box.id }
            kept.append(box)
        }
        isError = report?.isError ?? false
        at = last.at
        ms = last.ms
        // «nessun file scritto» non si ripete: cosa ha usato lo dice già la
        // riga dei passaggi.
        let used = self.steps.contains { $0.outcomes.contains { !$0.closes } }
        let said = [status.flatMap { $0 == answer || ($0.hasSuffix(Self.noFilesTail) && used) ? nil : $0 }, note]
        let foot = said.compactMap { $0 }.joined(separator: " ")
        footnote = foot.isEmpty ? nil : foot
    }
}

/// Una voce della chat: un messaggio com'è, o una run intera.
public enum ChatEntry: Equatable, Sendable, Identifiable {
    case message(PhoneChatMessage)
    case turn(id: String, AgentTurn)

    public var id: String {
        switch self {
        case .message(let message): return message.id
        case .turn(let id, _): return id
        }
    }

    /// Scritta dalla persona.
    public var isQuestion: Bool {
        if case .message(let message) = self { return message.isUser }
        return false
    }

    public var at: Date? {
        switch self {
        case .message(let message): return message.at
        case .turn(_, let turn): return turn.at
        }
    }
}

/// Raccoglie i messaggi per la chat. Tiene i passaggi già letti: la chat si
/// ricompone a ogni parola che arriva, e solo quello che cambia si rilegge.
public struct ChatGrouper: Sendable {
    private var read: [String: (message: PhoneChatMessage, step: AgentStep)] = [:]

    public init() {}

    /// Le voci, dalla più vecchia. [running]: il computer lavora adesso in
    /// questa chat.
    public mutating func entries(_ messages: [PhoneChatMessage], running: Bool = false) -> [ChatEntry] {
        let parts = messages.map { part(of: $0) }
        var entries: [ChatEntry] = []
        var at = 0
        while at < messages.count {
            guard parts[at] == .step else {
                entries.append(.message(messages[at]))
                at += 1
                continue
            }
            let start = at
            var steps: [AgentStep] = []
            var report: PhoneChatMessage?
            while at < messages.count, report == nil {
                let message = messages[at]
                switch parts[at] {
                case .step:
                    steps.append(step(message))
                case .report:
                    report = message
                case .note:
                    // Le note stanno fra due passaggi; l'ultima riga è il
                    // resoconto (salvata prima che i resoconti si dicessero).
                    let goesOn = at + 1 < messages.count && [.step, .note, .report].contains(parts[at + 1])
                    if goesOn || (running && at == messages.count - 1) {
                        steps.append(AgentStep(id: message.id, prose: message.content, outcomes: []))
                    } else {
                        report = message
                    }
                default:
                    break
                }
                guard [.step, .note, .report].contains(parts[at]) else { break }
                at += 1
            }
            // Una domanda o un messaggio in mezzo spezza la run: la parte
            // sopra ha lavorato, la risposta arriva sotto.
            let cut = at < messages.count
                ? parts[at] == .question || parts[at] == .added
                : running
            entries.append(.turn(id: messages[start].id, AgentTurn(
                steps: steps, report: report, isRunning: report == nil && cut, last: messages[at - 1])))
        }
        return entries
    }

    private mutating func part(of message: PhoneChatMessage) -> PhoneChatMessage.RunPart? {
        if message.isUser || message.isError || message.run != nil { return message.run }
        // Un computer di prima non dice la parte: un passaggio si riconosce
        // dalle intestazioni dei suoi strumenti.
        guard message.content.contains("**") else { return nil }
        return step(message).outcomes.isEmpty ? nil : .step
    }

    private mutating func step(_ message: PhoneChatMessage) -> AgentStep {
        if let known = read[message.id], known.message == message { return known.step }
        var step = AgentStep.parse(id: message.id, message.content)
        step.boxes = message.boxes
        read[message.id] = (message, step)
        return step
    }
}

extension ChatCopy {
    public static let copyAnswer = "Copia la risposta"
    public static let copyCode = "Copia"
    public static let copied = "Copiato"
    public static let code = "codice"
    public static let toLatest = "Vai all'ultimo messaggio"
    public static let waitsForYou = "Il Core aspetta te"
    public static let addedMidRun = "aggiunto mentre lavorava"
    public static let emptyTitle = "Cosa facciamo?"

    /// Le frasi pronte di una chat vuota: entrano nel campo, non partono.
    public static func starters(inProject: Bool) -> [String] {
        inProject
            ? ["A che punto è questo progetto?", "Cosa conviene fare adesso?", "Spiegami i file principali"]
            : ["Aiutami a organizzare la giornata", "Scriviamo insieme un messaggio",
               "Spiegami una cosa in parole semplici"]
    }

    /// «Ricerca nei file, Comando»: cosa ha usato, senza ripetizioni.
    public static func summary(_ turn: AgentTurn) -> String {
        var seen: [String] = []
        for outcome in turn.outcomes where !seen.contains(outcome.title) { seen.append(outcome.title) }
        return seen.isEmpty ? "Ragionamento" : seen.joined(separator: " · ")
    }

    /// «3 passaggi · 48 s».
    public static func facts(_ turn: AgentTurn) -> String {
        let count = max(turn.outcomes.count, 1)
        return [count == 1 ? "1 passaggio" : "\(count) passaggi", turn.ms.map(duration)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// «48 s», «2 min 5 s».
    public static func duration(_ ms: Int) -> String {
        let seconds = max(1, Int((Double(ms) / 1000).rounded()))
        guard seconds >= 60 else { return "\(seconds) s" }
        return seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds / 60) min \(seconds % 60) s"
    }

    /// Il giorno che si apre con [at], se il messaggio prima era di un altro.
    public static func day(
        _ at: Date?, after previous: Date?, now: Date = Date(), calendar: Calendar = .current
    ) -> String? {
        guard let at else { return nil }
        if let previous, calendar.isDate(previous, inSameDayAs: at) { return nil }
        if calendar.isDate(at, inSameDayAs: now) { return "Oggi" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(at, inSameDayAs: yesterday) { return "Ieri" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "it_IT")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = calendar.isDate(at, equalTo: now, toGranularity: .year) ? "EEE d MMM" : "d MMM yyyy"
        return format.string(from: at)
    }

    public static func clock(_ at: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: at)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
